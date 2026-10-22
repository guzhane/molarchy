package sysinfo

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

func put(t *testing.T, root, rel, content string) {
	t.Helper()
	p := filepath.Join(root, rel)
	if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

// fixture builds a fake /proc and /sys. busy=false/true moves the CPU and
// counters forward so two samples give known rates.
func fixture(t *testing.T, proc, sys string, busy bool) {
	t.Helper()
	if !busy {
		put(t, proc, "stat", "cpu  100 0 100 800 0 0 0 0 0 0\ncpu0 50 0 50 400 0 0 0 0 0 0\ncpu1 50 0 50 400 0 0 0 0 0 0\n")
		put(t, proc, "diskstats", "   8       0 sda 10 0 1000 0 10 0 2000 0 0 0 0\n   8       1 sda1 5 0 500 0 5 0 1000 0 0 0 0\n")
		put(t, proc, "net/dev", "Inter-|\n face |\n    lo: 999 0 0 0 0 0 0 0 999 0 0 0 0 0 0 0\n  wlan0: 1000 0 0 0 0 0 0 0 500 0 0 0 0 0 0 0\n")
		put(t, proc, "42/stat", "42 (my app) S 1 0 0 0 0 0 0 0 0 0 100 50 0 0 0 0 0 0 0 0 0 256 0\n")
	} else {
		// +100 ticks total per core, 50 of them busy on cpu0, 0 on cpu1
		put(t, proc, "stat", "cpu  150 0 100 950 0 0 0 0 0 0\ncpu0 100 0 50 450 0 0 0 0 0 0\ncpu1 50 0 50 500 0 0 0 0 0 0\n")
		put(t, proc, "diskstats", "   8       0 sda 20 0 3000 0 20 0 6000 0 0 0 0\n   8       1 sda1 10 0 1500 0 10 0 3000 0 0 0 0\n")
		put(t, proc, "net/dev", "Inter-|\n face |\n    lo: 9999 0 0 0 0 0 0 0 9999 0 0 0 0 0 0 0\n  wlan0: 3000 0 0 0 0 0 0 0 1500 0 0 0 0 0 0 0\n")
		put(t, proc, "42/stat", "42 (my app) S 1 0 0 0 0 0 0 0 0 0 150 100 0 0 0 0 0 0 0 0 0 256 0\n")
	}
	put(t, proc, "loadavg", "0.50 1.25 2.00 1/123 4567\n")
	put(t, proc, "uptime", "3725.12 1000.00\n")
	put(t, proc, "meminfo", "MemTotal:       16000000 kB\nMemFree:  1000000 kB\nMemAvailable:    4000000 kB\nSwapTotal:       2000000 kB\nSwapFree:        1500000 kB\n")
	put(t, proc, "pressure/memory", "some avg10=1.00 avg60=12.50 avg300=3.00 total=1\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n")
	put(t, proc, "self/mounts", "")
	put(t, sys, "block/sda/size", "1\n")
	put(t, sys, "class/hwmon/hwmon0/name", "coretemp\n")
	put(t, sys, "class/hwmon/hwmon0/temp1_input", "61000\n")
	put(t, sys, "class/hwmon/hwmon0/temp2_input", "93500\n")
	put(t, sys, "class/hwmon/hwmon1/name", "nvme\n")
	put(t, sys, "class/hwmon/hwmon1/temp1_input", "99000\n")
	put(t, sys, "class/power_supply/BAT0/capacity", "57\n")
	put(t, sys, "class/power_supply/BAT0/status", "Discharging\n")
	put(t, sys, "class/power_supply/BAT0/power_now", "7900000\n")
	put(t, sys, "class/power_supply/BAT0/energy_full", "40000000\n")
	put(t, sys, "class/power_supply/BAT0/energy_full_design", "60000000\n")
}

func collect(t *testing.T) Status {
	t.Helper()
	proc, sys := t.TempDir(), t.TempDir()
	fixture(t, proc, sys, false)
	scan := filepath.Join(t.TempDir(), "scan.json")
	put(t, filepath.Dir(scan), "scan.json", `{"totalBytes": 12884901888}`)
	c := NewCollector(Source{Proc: proc, Sys: sys, ScanFile: scan})
	c.prev = c.take()
	c.prev.at = time.Now().Add(-time.Second)
	fixture(t, proc, sys, true)
	return c.Collect(0)
}

func TestCPU(t *testing.T) {
	st := collect(t)
	if st.CPU.Percent != 25 {
		t.Errorf("total cpu = %v, want 25", st.CPU.Percent)
	}
	if len(st.CPU.PerCore) != 2 || st.CPU.PerCore[0] != 50 || st.CPU.PerCore[1] != 0 {
		t.Errorf("per core = %v, want [50 0]", st.CPU.PerCore)
	}
	if st.CPU.TempC == nil || *st.CPU.TempC != 93.5 {
		t.Errorf("temp = %v, want 93.5 from coretemp only", st.CPU.TempC)
	}
	if st.CPU.Load[2] != 2 || st.UptimeSec != 3725 {
		t.Errorf("load %v uptime %d", st.CPU.Load, st.UptimeSec)
	}
}

func TestMemoryAndPressure(t *testing.T) {
	st := collect(t)
	if st.Memory.UsedBytes != 12000000*1024 || st.Memory.SwapUsedBytes != 500000*1024 {
		t.Errorf("memory = %+v", st.Memory)
	}
	if st.Memory.PressureAvg60 == nil || *st.Memory.PressureAvg60 != 12.5 {
		t.Errorf("pressure = %v", st.Memory.PressureAvg60)
	}
}

func TestRatesSkipPartitionsAndLoopback(t *testing.T) {
	st := collect(t)
	// sda only: 2000 sectors read, 4000 written, over ~1 s.
	if r := st.DiskIO.ReadBytesPerSec; r < 900_000 || r > 1_100_000 {
		t.Errorf("read rate %v, want about 1 MB/s", r)
	}
	if len(st.Network) != 1 || st.Network[0].Iface != "wlan0" {
		t.Fatalf("network = %+v, want wlan0 only", st.Network)
	}
}

func TestBatteryAndProcesses(t *testing.T) {
	st := collect(t)
	b := st.Battery
	if b == nil || b.Percent != 57 || *b.Watts != 7.9 || *b.HealthPercent != 66.7 {
		t.Fatalf("battery = %+v", b)
	}
	p := st.Processes.ByCPU[0]
	if p.Name != "my app" || p.PID != 42 || p.CPUPercent < 90 {
		t.Errorf("top process = %+v, want 'my app' near 100%%", p)
	}
}

func TestHealthScore(t *testing.T) {
	st := collect(t)
	// pressure 15 + temp 15 + battery 10 + reclaimable 5
	if st.Health.Score != 55 || len(st.Health.Deductions) != 4 {
		t.Errorf("health = %+v", st.Health)
	}
	failed := 7
	st.FailedUnits = &failed
	st.Disks = []Disk{{Mount: "/", TotalBytes: 100, UsedBytes: 95}}
	h := Score(st)
	// + 20 (failed units, capped) + 25 (root disk) = 90 points in all
	if h.Score != 10 {
		t.Errorf("score = %d, want 10", h.Score)
	}
}
