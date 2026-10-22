package main

import (
	"fmt"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"

	"github.com/guzhane/molarchy/internal/human"
	"github.com/guzhane/molarchy/internal/sysinfo"
)

var (
	styleTitle = lipgloss.NewStyle().Bold(true).Foreground(lipgloss.Color("12"))
	styleDim   = lipgloss.NewStyle().Foreground(lipgloss.Color("8"))
	styleGood  = lipgloss.NewStyle().Foreground(lipgloss.Color("10")).Bold(true)
	styleWarn  = lipgloss.NewStyle().Foreground(lipgloss.Color("11")).Bold(true)
	styleBad   = lipgloss.NewStyle().Foreground(lipgloss.Color("9")).Bold(true)
	styleBox   = lipgloss.NewStyle().Border(lipgloss.RoundedBorder()).BorderForeground(lipgloss.Color("8")).Padding(0, 1)
)

type refreshed struct{ st sysinfo.Status }

type model struct {
	c        *sysinfo.Collector
	interval time.Duration
	st       *sysinfo.Status
	perCore  bool
	width    int
}

func newModel(c *sysinfo.Collector, interval time.Duration) *model {
	return &model{c: c, interval: interval}
}

func (m *model) refresh(wait time.Duration) tea.Cmd {
	return func() tea.Msg {
		time.Sleep(wait)
		return refreshed{m.c.Collect(500 * time.Millisecond)}
	}
}

func (m *model) Init() tea.Cmd { return m.refresh(0) }

func (m *model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.width = msg.Width
	case refreshed:
		m.st = &msg.st
		return m, m.refresh(m.interval)
	case tea.KeyMsg:
		switch msg.String() {
		case "q", "ctrl+c", "esc":
			return m, tea.Quit
		case "c":
			m.perCore = !m.perCore
		}
	}
	return m, nil
}

func meter(frac float64, width int) string {
	if frac < 0 {
		frac = 0
	}
	if frac > 1 {
		frac = 1
	}
	full := int(frac*float64(width) + 0.5)
	s := strings.Repeat("█", full) + styleDim.Render(strings.Repeat("░", width-full))
	switch {
	case frac > 0.9:
		return styleBad.Render(strings.Repeat("█", full)) + styleDim.Render(strings.Repeat("░", width-full))
	case frac > 0.75:
		return styleWarn.Render(strings.Repeat("█", full)) + styleDim.Render(strings.Repeat("░", width-full))
	}
	return s
}

func (m *model) View() string {
	if m.st == nil {
		return "\n  " + styleTitle.Render("molarchy status") + styleDim.Render("  sampling…")
	}
	st := m.st
	w := 38
	if m.width >= 100 {
		w = (m.width - 8) / 2
	}

	score := styleGood
	switch {
	case st.Health.Score < 60:
		score = styleBad
	case st.Health.Score < 85:
		score = styleWarn
	}
	header := fmt.Sprintf(" %s  %s  health %s   %s",
		styleTitle.Render("molarchy status"), st.Host, score.Render(fmt.Sprintf("%d/100", st.Health.Score)),
		styleDim.Render("up "+uptime(st.UptimeSec)))

	// CPU
	var cpu strings.Builder
	fmt.Fprintf(&cpu, "%s %s %5.1f%%\n", styleTitle.Render("CPU"), meter(st.CPU.Percent/100, w-16), st.CPU.Percent)
	if st.CPU.TempC != nil {
		fmt.Fprintf(&cpu, "temp %.0f °C  ", *st.CPU.TempC)
	}
	if len(st.CPU.Load) == 3 {
		fmt.Fprintf(&cpu, "load %.2f %.2f %.2f", st.CPU.Load[0], st.CPU.Load[1], st.CPU.Load[2])
	}
	if m.perCore {
		for i, p := range st.CPU.PerCore {
			fmt.Fprintf(&cpu, "\n%3d %s %5.1f%%", i, meter(p/100, w-16), p)
		}
	}

	// Memory
	var mem strings.Builder
	mt := st.Memory
	if mt.TotalBytes > 0 {
		fmt.Fprintf(&mem, "%s %s %s / %s\n", styleTitle.Render("RAM "), meter(float64(mt.UsedBytes)/float64(mt.TotalBytes), w-28),
			human.Bytes(mt.UsedBytes), human.Bytes(mt.TotalBytes))
	}
	if mt.SwapTotalBytes > 0 {
		fmt.Fprintf(&mem, "%s %s %s / %s", styleTitle.Render("Swap"), meter(float64(mt.SwapUsedBytes)/float64(mt.SwapTotalBytes), w-28),
			human.Bytes(mt.SwapUsedBytes), human.Bytes(mt.SwapTotalBytes))
	}
	if mt.PressureAvg60 != nil {
		fmt.Fprintf(&mem, "\npressure %.1f%%", *mt.PressureAvg60)
	}

	// Disks
	var dsk strings.Builder
	dsk.WriteString(styleTitle.Render("Disks"))
	for _, d := range st.Disks {
		if d.TotalBytes == 0 {
			continue
		}
		fmt.Fprintf(&dsk, "\n%-10s %s %s / %s", trim(d.Mount, 10), meter(float64(d.UsedBytes)/float64(d.TotalBytes), w-34),
			human.Bytes(d.UsedBytes), human.Bytes(d.TotalBytes))
	}
	fmt.Fprintf(&dsk, "\nI/O  read %s  write %s", human.Rate(st.DiskIO.ReadBytesPerSec), human.Rate(st.DiskIO.WriteBytesPerSec))
	if st.Reclaimable != nil {
		fmt.Fprintf(&dsk, "\n%s", styleDim.Render("reclaimable: "+human.Bytes(*st.Reclaimable)+" (molarchy clean)"))
	}

	// Network + battery
	var net strings.Builder
	net.WriteString(styleTitle.Render("Network"))
	for _, n := range st.Network {
		if n.RxBytesPerSec == 0 && n.TxBytesPerSec == 0 && len(st.Network) > 3 {
			continue
		}
		fmt.Fprintf(&net, "\n%-10s ↓ %-12s ↑ %s", trim(n.Iface, 10), human.Rate(n.RxBytesPerSec), human.Rate(n.TxBytesPerSec))
	}
	if b := st.Battery; b != nil {
		fmt.Fprintf(&net, "\n\n%s %s %.0f%% %s", styleTitle.Render("Battery"), meter(b.Percent/100, 8), b.Percent, strings.ToLower(b.Status))
		if b.Watts != nil {
			fmt.Fprintf(&net, " · %.1f W", *b.Watts)
		}
		if b.HealthPercent != nil {
			fmt.Fprintf(&net, " · wear %.0f%%", 100-*b.HealthPercent)
		}
	}

	// Processes
	var procs strings.Builder
	procs.WriteString(styleTitle.Render("Top CPU"))
	for _, p := range st.Processes.ByCPU {
		fmt.Fprintf(&procs, "\n%7d %-18s %5.1f%%", p.PID, trim(p.Name, 18), p.CPUPercent)
	}
	var memProcs strings.Builder
	memProcs.WriteString(styleTitle.Render("Top memory"))
	for _, p := range st.Processes.ByMemory {
		fmt.Fprintf(&memProcs, "\n%7d %-18s %9s", p.PID, trim(p.Name, 18), human.Bytes(p.RSSBytes))
	}

	box := styleBox.Width(w)
	var health strings.Builder
	health.WriteString(styleTitle.Render("Health"))
	if len(st.Health.Deductions) == 0 {
		health.WriteString("\n" + styleGood.Render("nothing to worry about"))
	}
	for _, d := range st.Health.Deductions {
		fmt.Fprintf(&health, "\n-%-3d %s", d.Points, d.Reason)
	}
	if st.FailedUnits == nil {
		health.WriteString("\n" + styleDim.Render("(systemd units not checked)"))
	}

	left := lipgloss.JoinVertical(lipgloss.Left, box.Render(cpu.String()), box.Render(mem.String()), box.Render(dsk.String()))
	right := lipgloss.JoinVertical(lipgloss.Left, box.Render(health.String()), box.Render(net.String()),
		box.Render(procs.String()), box.Render(memProcs.String()))
	var body string
	if m.width >= 100 {
		body = lipgloss.JoinHorizontal(lipgloss.Top, left, right)
	} else {
		body = lipgloss.JoinVertical(lipgloss.Left, left, right)
	}
	return header + "\n" + body + "\n " + styleDim.Render("c per-core · q quit")
}

// uptime: "3d 6h", "5h 12m", "42m".
func uptime(secs int64) string {
	d, h, m := secs/86400, secs%86400/3600, secs%3600/60
	switch {
	case d > 0:
		return fmt.Sprintf("%dd %dh", d, h)
	case h > 0:
		return fmt.Sprintf("%dh %dm", h, m)
	}
	return fmt.Sprintf("%dm", m)
}

func trim(s string, n int) string {
	r := []rune(s)
	if len(r) <= n {
		return s
	}
	return string(r[:n-1]) + "…"
}
