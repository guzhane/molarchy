package main

import (
	"fmt"
	"os"
	"os/exec"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"

	"github.com/guzhane/molarchy/internal/disk"
	"github.com/guzhane/molarchy/internal/human"
)

var (
	styleTitle  = lipgloss.NewStyle().Bold(true).Foreground(lipgloss.Color("12"))
	styleDim    = lipgloss.NewStyle().Foreground(lipgloss.Color("8"))
	styleSize   = lipgloss.NewStyle().Foreground(lipgloss.Color("11"))
	styleCursor = lipgloss.NewStyle().Reverse(true)
	styleMark   = lipgloss.NewStyle().Foreground(lipgloss.Color("13")).Bold(true)
	styleBar    = lipgloss.NewStyle().Foreground(lipgloss.Color("4"))
	styleWarn   = lipgloss.NewStyle().Foreground(lipgloss.Color("9")).Bold(true)
	styleOK     = lipgloss.NewStyle().Foreground(lipgloss.Color("10"))
)

type mode int

const (
	browsing mode = iota
	filtering
	confirming
)

type scanDone struct {
	tree *disk.Node
	errs []disk.WalkError
	err  error
}

type tick struct{}

type trashDone struct {
	trashed []*disk.Node
	output  string
	err     error
}

type model struct {
	root     string
	opts     disk.Options
	progress *disk.Progress
	scanning bool
	started  time.Time

	tree   *disk.Node
	cur    *disk.Node
	cursor int
	offset int
	marked map[*disk.Node]bool
	errs   int

	mode    mode
	filter  string
	message string
	width   int
	height  int
}

func newModel(root string, opts disk.Options) *model {
	return &model{root: root, opts: opts, marked: map[*disk.Node]bool{}}
}

func (m *model) scan() tea.Cmd {
	m.progress = &disk.Progress{}
	m.scanning = true
	m.started = time.Now()
	progress, root, opts := m.progress, m.root, m.opts
	return tea.Batch(
		func() tea.Msg {
			tree, errs, err := disk.Walk(root, opts, progress)
			return scanDone{tree, errs, err}
		},
		tickCmd(),
	)
}

func tickCmd() tea.Cmd {
	return tea.Tick(100*time.Millisecond, func(time.Time) tea.Msg { return tick{} })
}

func (m *model) Init() tea.Cmd { return m.scan() }

// visible: the current directory's children after the filter.
func (m *model) visible() []*disk.Node {
	if m.cur == nil {
		return nil
	}
	if m.filter == "" {
		return m.cur.Children
	}
	var out []*disk.Node
	f := strings.ToLower(m.filter)
	for _, c := range m.cur.Children {
		if strings.Contains(strings.ToLower(c.Name), f) {
			out = append(out, c)
		}
	}
	return out
}

func (m *model) selected() *disk.Node {
	v := m.visible()
	if m.cursor >= 0 && m.cursor < len(v) {
		return v[m.cursor]
	}
	return nil
}

func (m *model) listHeight() int {
	h := m.height - 5
	if h < 3 {
		h = 3
	}
	return h
}

func (m *model) clamp() {
	n := len(m.visible())
	if m.cursor >= n {
		m.cursor = n - 1
	}
	if m.cursor < 0 {
		m.cursor = 0
	}
	if m.cursor < m.offset {
		m.offset = m.cursor
	}
	if h := m.listHeight(); m.cursor >= m.offset+h {
		m.offset = m.cursor - h + 1
	}
}

func (m *model) enter(n *disk.Node) {
	if n == nil || !n.IsDir || len(n.Children) == 0 {
		return
	}
	m.cur, m.cursor, m.offset, m.filter = n, 0, 0, ""
}

func (m *model) back() {
	if m.cur == nil || m.cur.Parent == nil {
		return
	}
	child := m.cur
	m.cur, m.filter = m.cur.Parent, ""
	for i, c := range m.cur.Children {
		if c == child {
			m.cursor = i
		}
	}
	m.offset = 0
	m.clamp()
}

func (m *model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.width, m.height = msg.Width, msg.Height
		m.clamp()
		return m, nil

	case tick:
		if m.scanning {
			return m, tickCmd()
		}
		return m, nil

	case scanDone:
		m.scanning = false
		if msg.err != nil {
			m.message = styleWarn.Render(msg.err.Error())
			return m, nil
		}
		m.tree, m.cur, m.cursor, m.offset = msg.tree, msg.tree, 0, 0
		m.errs = len(msg.errs)
		m.marked = map[*disk.Node]bool{}
		return m, nil

	case trashDone:
		for _, n := range msg.trashed {
			disk.Remove(n)
			delete(m.marked, n)
		}
		if msg.err != nil {
			m.message = styleWarn.Render("trash: " + firstLine(msg.output, msg.err.Error()))
		} else {
			m.message = styleOK.Render(fmt.Sprintf("Moved %d to Trash", len(msg.trashed)))
		}
		m.clamp()
		return m, nil

	case tea.KeyMsg:
		return m.key(msg)
	}
	return m, nil
}

func (m *model) key(k tea.KeyMsg) (tea.Model, tea.Cmd) {
	// Fast typing or a paste arrives as one event ("/rey"); handle each rune
	// as its own key so "/" still opens the filter.
	if k.Type == tea.KeyRunes && len(k.Runes) > 1 {
		var cmds []tea.Cmd
		for _, r := range k.Runes {
			_, cmd := m.key(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{r}})
			cmds = append(cmds, cmd)
		}
		return m, tea.Batch(cmds...)
	}
	s := k.String()
	if s == "ctrl+c" {
		return m, tea.Quit
	}

	switch m.mode {
	case filtering:
		switch k.Type {
		case tea.KeyEnter, tea.KeyEsc:
			if k.Type == tea.KeyEsc {
				m.filter = ""
			}
			m.mode = browsing
		case tea.KeyBackspace:
			if m.filter != "" {
				m.filter = m.filter[:len(m.filter)-1]
			}
		case tea.KeyRunes, tea.KeySpace:
			m.filter += string(k.Runes)
		}
		m.cursor, m.offset = 0, 0
		return m, nil

	case confirming:
		m.mode = browsing
		if s == "y" || s == "Y" {
			return m, m.trash()
		}
		m.message = "Cancelled"
		return m, nil
	}

	if m.scanning {
		if s == "q" {
			return m, tea.Quit
		}
		return m, nil
	}
	m.message = ""
	switch s {
	case "q":
		return m, tea.Quit
	case "up", "k":
		m.cursor--
	case "down", "j":
		m.cursor++
	case "pgup":
		m.cursor -= m.listHeight()
	case "pgdown":
		m.cursor += m.listHeight()
	case "home", "g":
		m.cursor = 0
	case "end", "G":
		m.cursor = len(m.visible()) - 1
	case "right", "l", "enter":
		m.enter(m.selected())
	case "left", "h", "backspace":
		m.back()
	case "/":
		m.mode, m.filter = filtering, ""
	case " ":
		if n := m.selected(); n != nil {
			if m.marked[n] {
				delete(m.marked, n)
			} else {
				m.marked[n] = true
			}
			m.cursor++
		}
	case "d":
		if len(m.marked) == 0 {
			if n := m.selected(); n != nil {
				m.marked[n] = true
			}
		}
		if len(m.marked) > 0 {
			m.mode = confirming
		}
	case "o":
		if n := m.selected(); n != nil {
			cmd := exec.Command("xdg-open", n.Path)
			if err := cmd.Start(); err != nil {
				m.message = styleWarn.Render("xdg-open: " + err.Error())
			} else {
				go cmd.Wait()
			}
		}
	case "r":
		return m, m.scan()
	}
	m.clamp()
	return m, nil
}

// trash hands the marked paths to `molarchy trash-path`, which applies the
// same safety checks, whitelist and audit log as every other deletion.
func (m *model) trash() tea.Cmd {
	nodes := make([]*disk.Node, 0, len(m.marked))
	for n := range m.marked {
		nodes = append(nodes, n)
	}
	self := os.Getenv("MOLARCHY_SELF")
	return func() tea.Msg {
		if self == "" {
			return trashDone{err: fmt.Errorf("run this through `molarchy analyze` to delete")}
		}
		var trashed []*disk.Node
		var out strings.Builder
		var lastErr error
		for _, n := range nodes {
			cmd := exec.Command(self, "trash-path", n.Path)
			b, err := cmd.CombinedOutput()
			out.Write(b)
			if _, statErr := os.Lstat(n.Path); os.IsNotExist(statErr) {
				trashed = append(trashed, n)
			} else if err != nil {
				lastErr = err
			}
		}
		return trashDone{trashed: trashed, output: out.String(), err: lastErr}
	}
}

func firstLine(s, fallback string) string {
	for _, l := range strings.Split(s, "\n") {
		if l = strings.TrimSpace(l); l != "" {
			return l
		}
	}
	return fallback
}

func (m *model) View() string {
	var b strings.Builder
	if m.scanning || m.tree == nil {
		fmt.Fprintf(&b, "\n  %s %s\n\n", styleTitle.Render("Scanning"), m.root)
		if m.progress != nil {
			fmt.Fprintf(&b, "  %s files · %s · %s\n",
				human.Count(m.progress.Files.Load()), human.Bytes(m.progress.Bytes.Load()),
				time.Since(m.started).Round(100*time.Millisecond))
		}
		if m.message != "" {
			fmt.Fprintf(&b, "\n  %s\n", m.message)
		}
		b.WriteString(styleDim.Render("\n  q quit"))
		return b.String()
	}

	header := fmt.Sprintf(" %s  %s", styleTitle.Render(m.cur.Path), styleSize.Render(human.Bytes(m.cur.Bytes)))
	if m.errs > 0 {
		header += styleDim.Render(fmt.Sprintf("  (%d unreadable)", m.errs))
	}
	b.WriteString(header + "\n\n")

	v := m.visible()
	total := m.cur.Bytes
	if total <= 0 {
		total = 1
	}
	nameWidth := m.width - 34
	if nameWidth < 10 {
		nameWidth = 10
	}
	h := m.listHeight()
	for i := m.offset; i < len(v) && i < m.offset+h; i++ {
		n := v[i]
		frac := float64(n.Bytes) / float64(total)
		bar := styleBar.Render(meter(frac, 12))
		name := n.Name
		if n.IsDir {
			name += "/"
		}
		if len([]rune(name)) > nameWidth {
			name = string([]rune(name)[:nameWidth-1]) + "…"
		}
		mark := "  "
		if m.marked[n] {
			mark = styleMark.Render("● ")
		}
		row := fmt.Sprintf("%s%10s %5.1f%% %s %s", mark, human.Bytes(n.Bytes), frac*100, bar, name)
		if i == m.cursor {
			row = styleCursor.Render(row)
		}
		b.WriteString(row + "\n")
	}
	for i := len(v) - m.offset; i < h; i++ {
		b.WriteString("\n")
	}

	switch {
	case m.mode == filtering:
		b.WriteString("\n /" + m.filter + "▏")
	case m.mode == confirming:
		var size int64
		for n := range m.marked {
			size += n.Bytes
		}
		b.WriteString("\n " + styleWarn.Render(fmt.Sprintf("Move %d item(s), %s, to Trash? y/n", len(m.marked), human.Bytes(size))))
	case m.message != "":
		b.WriteString("\n " + m.message)
	default:
		help := "↑↓ move · → open · ← back · / filter · space mark · d trash · o open · r rescan · q quit"
		if m.filter != "" {
			help = "filter: " + m.filter + " · " + help
		}
		b.WriteString("\n " + styleDim.Render(help))
	}
	return b.String()
}

func meter(frac float64, width int) string {
	full := int(frac*float64(width) + 0.5)
	if full > width {
		full = width
	}
	return strings.Repeat("█", full) + strings.Repeat("·", width-full)
}
