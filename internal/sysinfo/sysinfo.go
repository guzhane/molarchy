// Package sysinfo reads system state from /proc and /sys (SPEC §9.8).
// Rates need two samples; Collect takes one, waits, and takes another.
package sysinfo

import (
	"bufio"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// Source points at /proc and /sys, so tests can use fixtures.
type Source struct {
	Proc     string
	Sys      string
	ScanFile string // molarchy's scan.json, for the reclaimable figure
	// Commands are skipped when false (tests, or no systemd).
	RunCommands bool
}

// DefaultSource is the live system.
func DefaultSource() Source {
	cache := os.Getenv("XDG_CACHE_HOME")
	if cache == "" {
		home, _ := os.UserHomeDir()
		cache = filepath.Join(home, ".cache")
	}
	return Source{Proc: "/proc", Sys: "/sys", ScanFile: filepath.Join(cache, "molarchy", "scan.json"), RunCommands: true}
}

type CPU struct {
	Percent float64   `json:"percent"`
	PerCore []float64 `json:"perCore"`
	Load    []float64 `json:"load"`
	TempC   *float64  `json:"tempC"`
}

type Memory struct {
	TotalBytes     int64    `json:"totalBytes"`
	UsedBytes      int64    `json:"usedBytes"`
	AvailableBytes int64    `json:"availableBytes"`
	SwapTotalBytes int64    `json:"swapTotalBytes"`
	SwapUsedBytes  int64    `json:"swapUsedBytes"`
	PressureAvg60  *float64 `json:"pressureAvg60"`
}

type Disk struct {
	Mount      string `json:"mount"`
	Device     string `json:"device"`
	FSType     string `json:"fstype"`
	TotalBytes int64  `json:"totalBytes"`
	UsedBytes  int64  `json:"usedBytes"`
}

type DiskIO struct {
	ReadBytesPerSec  float64 `json:"readBytesPerSec"`
	WriteBytesPerSec float64 `json:"writeBytesPerSec"`
}

type Net struct {
	Iface         string  `json:"iface"`
	RxBytesPerSec float64 `json:"rxBytesPerSec"`
	TxBytesPerSec float64 `json:"txBytesPerSec"`
}

type Battery struct {
	Percent       float64  `json:"percent"`
	Status        string   `json:"status"`
	Watts         *float64 `json:"watts"`
	HealthPercent *float64 `json:"healthPercent"`
}

type Proc struct {
	PID        int     `json:"pid"`
	Name       string  `json:"name"`
	CPUPercent float64 `json:"cpuPercent"`
	RSSBytes   int64   `json:"rssBytes"`
}

type Deduction struct {
	Reason string `json:"reason"`
	Points int    `json:"points"`
}

type Health struct {
	Score      int         `json:"score"`
	Deductions []Deduction `json:"deductions"`
}

type Status struct {
	Schema      int       `json:"schema"`
	GeneratedAt string    `json:"generatedAt"`
	Host        string    `json:"host"`
	UptimeSec   int64     `json:"uptimeSec"`
	Health      Health    `json:"health"`
	CPU         CPU       `json:"cpu"`
	Memory      Memory    `json:"memory"`
	Disks       []Disk    `json:"disks"`
	DiskIO      DiskIO    `json:"diskIO"`
	Network     []Net     `json:"network"`
	Battery     *Battery  `json:"battery"`
	Processes   Processes `json:"processes"`
	FailedUnits *int      `json:"failedUnits"`
	Reclaimable *int64    `json:"reclaimableBytes"`
}

type Processes struct {
	ByCPU    []Proc `json:"byCPU"`
	ByMemory []Proc `json:"byMemory"`
}

// sample is everything that needs a before/after to become a rate.
type sample struct {
	at       time.Time
	cpu      [][2]uint64 // total, idle; index 0 is the aggregate
	diskRead uint64      // bytes
	diskWrit uint64
	net      map[string][2]uint64
	procs    map[int]procSample
}

type procSample struct {
	name  string
	ticks uint64
	rss   int64
}

// Collector keeps the previous sample so repeated calls give rates.
type Collector struct {
	src  Source
	prev *sample
}

func NewCollector(src Source) *Collector { return &Collector{src: src} }

// Collect returns the current status. The first call samples twice, gap apart.
func (c *Collector) Collect(gap time.Duration) Status {
	if c.prev == nil {
		c.prev = c.take()
		time.Sleep(gap)
	}
	cur := c.take()
	st := c.build(c.prev, cur)
	c.prev = cur
	return st
}

func (c *Collector) path(base string, parts ...string) string {
	return filepath.Join(append([]string{base}, parts...)...)
}

func (c *Collector) take() *sample {
	s := &sample{at: time.Now(), net: map[string][2]uint64{}, procs: map[int]procSample{}}
	s.cpu = readCPU(c.path(c.src.Proc, "stat"))
	s.diskRead, s.diskWrit = readDiskStats(c.path(c.src.Proc, "diskstats"), c.path(c.src.Sys, "block"))
	s.net = readNetDev(c.path(c.src.Proc, "net", "dev"))
	s.procs = readProcs(c.src.Proc)
	return s
}

func (c *Collector) build(a, b *sample) Status {
	secs := b.at.Sub(a.at).Seconds()
	if secs <= 0 {
		secs = 1
	}
	host, _ := os.Hostname()
	st := Status{Schema: 1, GeneratedAt: time.Now().UTC().Format(time.RFC3339), Host: host}
	st.UptimeSec = readUptime(c.path(c.src.Proc, "uptime"))

	// CPU
	for i := range b.cpu {
		if i >= len(a.cpu) {
			break
		}
		dt := float64(b.cpu[i][0] - a.cpu[i][0])
		di := float64(b.cpu[i][1] - a.cpu[i][1])
		pct := 0.0
		if dt > 0 {
			pct = round1(100 * (dt - di) / dt)
		}
		if i == 0 {
			st.CPU.Percent = pct
		} else {
			st.CPU.PerCore = append(st.CPU.PerCore, pct)
		}
	}
	st.CPU.Load = readLoad(c.path(c.src.Proc, "loadavg"))
	st.CPU.TempC = readCPUTemp(c.path(c.src.Sys, "class", "hwmon"))

	st.Memory = readMemory(c.path(c.src.Proc, "meminfo"))
	st.Memory.PressureAvg60 = readPressure(c.path(c.src.Proc, "pressure", "memory"))
	st.Disks = readDisks(c.path(c.src.Proc, "self", "mounts"))
	st.DiskIO = DiskIO{
		ReadBytesPerSec:  round1(float64(b.diskRead-a.diskRead) / secs),
		WriteBytesPerSec: round1(float64(b.diskWrit-a.diskWrit) / secs),
	}
	for iface, cur := range b.net {
		prev, ok := a.net[iface]
		if !ok {
			continue
		}
		st.Network = append(st.Network, Net{iface, round1(float64(cur[0]-prev[0]) / secs), round1(float64(cur[1]-prev[1]) / secs)})
	}
	sort.Slice(st.Network, func(i, j int) bool { return st.Network[i].Iface < st.Network[j].Iface })
	st.Battery = readBattery(c.path(c.src.Sys, "class", "power_supply"))
	st.Processes = topProcs(a.procs, b.procs, secs)
	if c.src.RunCommands {
		st.FailedUnits = failedUnits()
	}
	st.Reclaimable = readReclaimable(c.src.ScanFile)
	st.Health = Score(st)
	return st
}

// Score applies the health deductions from SPEC §9.8.
func Score(st Status) Health {
	h := Health{Score: 100, Deductions: []Deduction{}}
	take := func(points int, reason string) {
		h.Score -= points
		h.Deductions = append(h.Deductions, Deduction{reason, points})
	}
	for _, d := range st.Disks {
		if d.Mount != "/" || d.TotalBytes == 0 {
			continue
		}
		used := float64(d.UsedBytes) / float64(d.TotalBytes)
		switch {
		case used > 0.9:
			take(25, "root disk over 90% full")
		case used > 0.8:
			take(10, "root disk over 80% full")
		}
	}
	if p := st.Memory.PressureAvg60; p != nil && *p > 10 {
		take(15, "memory pressure")
	}
	if st.FailedUnits != nil && *st.FailedUnits > 0 {
		pts := 5 * *st.FailedUnits
		if pts > 20 {
			pts = 20
		}
		take(pts, strconv.Itoa(*st.FailedUnits)+" failed systemd unit(s)")
	}
	if t := st.CPU.TempC; t != nil && *t > 90 {
		take(15, "CPU above 90 °C")
	}
	if b := st.Battery; b != nil && b.HealthPercent != nil && *b.HealthPercent < 70 {
		take(10, "battery below 70% of design capacity")
	}
	if r := st.Reclaimable; r != nil && *r > 10<<30 {
		take(5, "over 10 GiB reclaimable (molarchy clean)")
	}
	if h.Score < 0 {
		h.Score = 0
	}
	return h
}

// --- readers --------------------------------------------------------------

func lines(path string) []string {
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer f.Close()
	var out []string
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 64*1024), 1024*1024)
	for sc.Scan() {
		out = append(out, sc.Text())
	}
	return out
}

func readFile(path string) string {
	b, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(b))
}

func atoi64(s string) int64 {
	n, _ := strconv.ParseInt(strings.TrimSpace(s), 10, 64)
	return n
}

func atou(s string) uint64 {
	n, _ := strconv.ParseUint(s, 10, 64)
	return n
}

func round1(f float64) float64 { return float64(int64(f*10+0.5)) / 10 }

func readCPU(path string) [][2]uint64 {
	var out [][2]uint64
	for _, l := range lines(path) {
		f := strings.Fields(l)
		if len(f) < 5 || !strings.HasPrefix(f[0], "cpu") {
			continue
		}
		var total uint64
		for _, v := range f[1:] {
			total += atou(v)
		}
		// guest time is already counted in user, so drop it from the total
		if len(f) > 10 {
			total -= atou(f[9]) + atou(f[10])
		}
		idle := atou(f[4])
		if len(f) > 5 {
			idle += atou(f[5]) // iowait
		}
		out = append(out, [2]uint64{total, idle})
	}
	return out
}

func readLoad(path string) []float64 {
	f := strings.Fields(readFile(path))
	out := []float64{}
	for i := 0; i < 3 && i < len(f); i++ {
		v, _ := strconv.ParseFloat(f[i], 64)
		out = append(out, v)
	}
	return out
}

func readUptime(path string) int64 {
	f := strings.Fields(readFile(path))
	if len(f) == 0 {
		return 0
	}
	v, _ := strconv.ParseFloat(f[0], 64)
	return int64(v)
}

func readMemory(path string) Memory {
	kv := map[string]int64{}
	for _, l := range lines(path) {
		k, v, ok := strings.Cut(l, ":")
		if !ok {
			continue
		}
		f := strings.Fields(v)
		if len(f) > 0 {
			kv[k] = atoi64(f[0]) * 1024
		}
	}
	m := Memory{TotalBytes: kv["MemTotal"], AvailableBytes: kv["MemAvailable"], SwapTotalBytes: kv["SwapTotal"]}
	m.UsedBytes = m.TotalBytes - m.AvailableBytes
	m.SwapUsedBytes = kv["SwapTotal"] - kv["SwapFree"]
	return m
}

func readPressure(path string) *float64 {
	for _, l := range lines(path) {
		if !strings.HasPrefix(l, "some ") {
			continue
		}
		for _, f := range strings.Fields(l) {
			if v, ok := strings.CutPrefix(f, "avg60="); ok {
				p, err := strconv.ParseFloat(v, 64)
				if err == nil {
					return &p
				}
			}
		}
	}
	return nil
}

var realFS = map[string]bool{"ext4": true, "ext3": true, "btrfs": true, "xfs": true, "f2fs": true,
	"vfat": true, "exfat": true, "ntfs3": true, "zfs": true, "bcachefs": true}

func readDisks(path string) []Disk {
	seen := map[string]bool{}
	disks := []Disk{}
	for _, l := range lines(path) {
		f := strings.Fields(l)
		if len(f) < 3 || !realFS[f[2]] || seen[f[0]] {
			continue
		}
		mount := strings.ReplaceAll(f[1], `\040`, " ")
		var fs syscall.Statfs_t
		if err := syscall.Statfs(mount, &fs); err != nil {
			continue
		}
		seen[f[0]] = true
		total := int64(fs.Blocks) * fs.Bsize
		free := int64(fs.Bavail) * fs.Bsize
		disks = append(disks, Disk{mount, f[0], f[2], total, total - free})
	}
	return disks
}

// readDiskStats sums sectors read/written for whole disks (not partitions).
func readDiskStats(path, blockDir string) (read, written uint64) {
	for _, l := range lines(path) {
		f := strings.Fields(l)
		if len(f) < 10 {
			continue
		}
		name := f[2]
		if strings.HasPrefix(name, "loop") || strings.HasPrefix(name, "ram") || strings.HasPrefix(name, "zram") {
			continue
		}
		if _, err := os.Stat(filepath.Join(blockDir, name)); err != nil {
			continue // partitions only appear under their disk
		}
		read += atou(f[5]) * 512
		written += atou(f[9]) * 512
	}
	return
}

func readNetDev(path string) map[string][2]uint64 {
	out := map[string][2]uint64{}
	for _, l := range lines(path) {
		name, rest, ok := strings.Cut(l, ":")
		if !ok {
			continue
		}
		name = strings.TrimSpace(name)
		f := strings.Fields(rest)
		if name == "lo" || len(f) < 9 {
			continue
		}
		out[name] = [2]uint64{atou(f[0]), atou(f[8])}
	}
	return out
}

func readCPUTemp(hwmon string) *float64 {
	known := map[string]bool{"coretemp": true, "k10temp": true, "zenpower": true, "cpu_thermal": true, "acpitz": true}
	dirs, _ := filepath.Glob(filepath.Join(hwmon, "hwmon*"))
	var best float64
	found := false
	for _, d := range dirs {
		if !known[readFile(filepath.Join(d, "name"))] {
			continue
		}
		inputs, _ := filepath.Glob(filepath.Join(d, "temp*_input"))
		for _, in := range inputs {
			v := float64(atoi64(readFile(in))) / 1000
			if v > best {
				best, found = v, true
			}
		}
	}
	if !found {
		return nil
	}
	return &best
}

func readBattery(dir string) *Battery {
	bats, _ := filepath.Glob(filepath.Join(dir, "BAT*"))
	if len(bats) == 0 {
		return nil
	}
	d := bats[0]
	b := &Battery{Percent: float64(atoi64(readFile(filepath.Join(d, "capacity")))), Status: readFile(filepath.Join(d, "status"))}
	if p := atoi64(readFile(filepath.Join(d, "power_now"))); p > 0 {
		w := round1(float64(p) / 1e6)
		b.Watts = &w
	} else if cur, volt := atoi64(readFile(filepath.Join(d, "current_now"))), atoi64(readFile(filepath.Join(d, "voltage_now"))); cur > 0 && volt > 0 {
		w := round1(float64(cur) * float64(volt) / 1e12)
		b.Watts = &w
	}
	full, design := atoi64(readFile(filepath.Join(d, "energy_full"))), atoi64(readFile(filepath.Join(d, "energy_full_design")))
	if design == 0 {
		full, design = atoi64(readFile(filepath.Join(d, "charge_full"))), atoi64(readFile(filepath.Join(d, "charge_full_design")))
	}
	if design > 0 {
		h := round1(100 * float64(full) / float64(design))
		b.HealthPercent = &h
	}
	return b
}

func readProcs(proc string) map[int]procSample {
	out := map[int]procSample{}
	entries, _ := os.ReadDir(proc)
	page := int64(os.Getpagesize())
	for _, e := range entries {
		pid, err := strconv.Atoi(e.Name())
		if err != nil {
			continue
		}
		stat := readFile(filepath.Join(proc, e.Name(), "stat"))
		// comm is in parentheses and may contain spaces.
		open, close := strings.IndexByte(stat, '('), strings.LastIndexByte(stat, ')')
		if open < 0 || close < open {
			continue
		}
		f := strings.Fields(stat[close+1:])
		if len(f) < 22 {
			continue
		}
		out[pid] = procSample{
			name:  stat[open+1 : close],
			ticks: atou(f[11]) + atou(f[12]),
			rss:   atoi64(f[21]) * page,
		}
	}
	return out
}

const clockTicks = 100 // USER_HZ on Linux

func topProcs(a, b map[int]procSample, secs float64) Processes {
	var all []Proc
	for pid, cur := range b {
		p := Proc{PID: pid, Name: cur.name, RSSBytes: cur.rss}
		if prev, ok := a[pid]; ok && cur.ticks >= prev.ticks {
			p.CPUPercent = round1(100 * float64(cur.ticks-prev.ticks) / clockTicks / secs)
		}
		all = append(all, p)
	}
	byCPU := append([]Proc(nil), all...)
	sort.Slice(byCPU, func(i, j int) bool {
		if byCPU[i].CPUPercent != byCPU[j].CPUPercent {
			return byCPU[i].CPUPercent > byCPU[j].CPUPercent
		}
		return byCPU[i].RSSBytes > byCPU[j].RSSBytes
	})
	byMem := append([]Proc(nil), all...)
	sort.Slice(byMem, func(i, j int) bool { return byMem[i].RSSBytes > byMem[j].RSSBytes })
	top := func(p []Proc) []Proc {
		if len(p) > 5 {
			return p[:5]
		}
		return p
	}
	return Processes{ByCPU: top(byCPU), ByMemory: top(byMem)}
}

func failedUnits() *int {
	n := 0
	ok := false
	for _, args := range [][]string{{"--failed", "--no-legend", "--plain"}, {"--user", "--failed", "--no-legend", "--plain"}} {
		out, err := exec.Command("systemctl", args...).Output()
		if err != nil {
			continue
		}
		ok = true
		for _, l := range strings.Split(strings.TrimSpace(string(out)), "\n") {
			if strings.TrimSpace(l) != "" {
				n++
			}
		}
	}
	if !ok {
		return nil
	}
	return &n
}

func readReclaimable(path string) *int64 {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	var scan struct {
		TotalBytes *int64 `json:"totalBytes"`
	}
	if json.Unmarshal(b, &scan) != nil {
		return nil
	}
	return scan.TotalBytes
}
