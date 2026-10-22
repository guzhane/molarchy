// molarchy-analyze: interactive disk explorer, or a JSON size tree (SPEC §9.7).
// Started by `molarchy analyze`, which sets MOLARCHY_SELF so deletions go back
// through the CLI's safety checks, whitelist and audit log.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	tea "github.com/charmbracelet/bubbletea"

	"github.com/guzhane/molarchy/internal/disk"
)

var version = "dev"

func main() {
	jsonOut := flag.Bool("json", false, "print a JSON size tree instead of the TUI")
	depth := flag.Int("depth", 2, "levels of children in --json output")
	allMounts := flag.Bool("all-mounts", false, "descend into other filesystems")
	showVersion := flag.Bool("version", false, "print the version")
	flag.Usage = func() {
		fmt.Fprintln(os.Stderr, "Usage: molarchy analyze [path] [--json] [--depth N] [--all-mounts]")
		flag.PrintDefaults()
	}
	args := parseInterspersed(os.Args[1:])
	if *showVersion {
		fmt.Println("molarchy-analyze", version)
		return
	}

	root := ""
	if len(args) > 0 {
		root = args[0]
	}
	if root == "" {
		root, _ = os.UserHomeDir()
	}
	if strings.HasPrefix(root, "~/") {
		home, _ := os.UserHomeDir()
		root = filepath.Join(home, root[2:])
	}
	opts := disk.Options{AllMounts: *allMounts}

	if *jsonOut {
		os.Exit(printJSON(root, *depth, opts))
	}

	m := newModel(root, opts)
	if _, err := tea.NewProgram(m, tea.WithAltScreen()).Run(); err != nil {
		fmt.Fprintln(os.Stderr, "molarchy analyze:", err)
		os.Exit(1)
	}
}

// parseInterspersed lets flags come after the path, like the bash CLI:
// `molarchy analyze ~ --json`. The standard flag package stops at the first
// positional argument.
func parseInterspersed(args []string) []string {
	var positional []string
	for {
		if err := flag.CommandLine.Parse(args); err != nil {
			os.Exit(2)
		}
		args = flag.Args()
		if len(args) == 0 {
			return positional
		}
		positional = append(positional, args[0])
		args = args[1:]
	}
}

func printJSON(root string, depth int, opts disk.Options) int {
	out := map[string]any{"schema": 1, "root": root}
	tree, errs, err := disk.Walk(root, opts, nil)
	switch {
	case err != nil:
		out["scanStatus"] = "unavailable"
		out["errors"] = []disk.WalkError{{Path: root, Err: err.Error()}}
	case len(errs) > 0:
		out["scanStatus"] = "partial"
		if len(errs) > 100 {
			errs = errs[:100]
		}
		out["errors"] = errs
	default:
		out["scanStatus"] = "complete"
	}
	if tree != nil {
		j := disk.ToJSON(tree, depth)
		out["totalBytes"] = j.Bytes
		out["children"] = j.Children
	}
	enc := json.NewEncoder(os.Stdout)
	if err := enc.Encode(out); err != nil {
		fmt.Fprintln(os.Stderr, "molarchy analyze:", err)
		return 1
	}
	if err != nil {
		return 1
	}
	return 0
}
