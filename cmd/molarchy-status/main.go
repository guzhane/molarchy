// molarchy-status: a read-only system dashboard (SPEC §9.8). JSON when piped
// or with --json; --watch streams one JSON object per line.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"time"

	tea "github.com/charmbracelet/bubbletea"

	"github.com/guzhane/molarchy/internal/sysinfo"
)

var version = "dev"

func main() {
	jsonOut := flag.Bool("json", false, "print JSON instead of the dashboard")
	watch := flag.Bool("watch", false, "with --json: stream a JSON object per interval")
	interval := flag.Duration("interval", 2*time.Second, "refresh interval")
	showVersion := flag.Bool("version", false, "print the version")
	flag.Usage = func() {
		fmt.Fprintln(os.Stderr, "Usage: molarchy status [--json] [--watch] [--interval 2s]")
		flag.PrintDefaults()
	}
	flag.Parse()
	if *showVersion {
		fmt.Println("molarchy-status", version)
		return
	}
	if *interval < 200*time.Millisecond {
		*interval = 200 * time.Millisecond
	}

	c := sysinfo.NewCollector(sysinfo.DefaultSource())
	if *jsonOut || *watch || !isTerminal(os.Stdout) {
		enc := json.NewEncoder(os.Stdout)
		gap := 500 * time.Millisecond
		for {
			if err := enc.Encode(c.Collect(gap)); err != nil {
				os.Exit(1)
			}
			if !*watch {
				return
			}
			time.Sleep(*interval)
		}
	}

	if _, err := tea.NewProgram(newModel(c, *interval), tea.WithAltScreen()).Run(); err != nil {
		fmt.Fprintln(os.Stderr, "molarchy status:", err)
		os.Exit(1)
	}
}

func isTerminal(f *os.File) bool {
	info, err := f.Stat()
	return err == nil && info.Mode()&os.ModeCharDevice != 0
}
