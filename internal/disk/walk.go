// Package disk walks a directory tree and sizes it the way `du -B1` does:
// allocated blocks, hard links counted once, one filesystem unless asked.
package disk

import (
	"os"
	"path/filepath"
	"sort"
	"sync"
	"sync/atomic"
	"syscall"
)

// Node is one file or directory. Bytes is the total for a directory.
type Node struct {
	Name     string
	Path     string
	Bytes    int64
	IsDir    bool
	Children []*Node
	Parent   *Node
}

// WalkError is a path that could not be read.
type WalkError struct {
	Path string `json:"path"`
	Err  string `json:"error"`
}

// Progress is updated while a walk runs, for live display.
type Progress struct {
	Files atomic.Int64
	Bytes atomic.Int64
}

// Options control a walk.
type Options struct {
	AllMounts bool // cross filesystem boundaries
	Workers   int  // concurrent directory reads; 0 means 16
}

type walker struct {
	opts     Options
	dev      uint64
	progress *Progress
	sem      chan struct{}

	mu     sync.Mutex
	seen   map[[2]uint64]bool // dev, inode of multiply-linked files
	errors []WalkError
}

// Walk sizes the tree under root. Unreadable paths are collected in errors
// rather than aborting the walk.
func Walk(root string, opts Options, progress *Progress) (*Node, []WalkError, error) {
	root, err := filepath.Abs(root)
	if err != nil {
		return nil, nil, err
	}
	info, err := os.Lstat(root)
	if err != nil {
		return nil, nil, err
	}
	if progress == nil {
		progress = &Progress{}
	}
	if opts.Workers <= 0 {
		opts.Workers = 16
	}
	w := &walker{
		opts:     opts,
		progress: progress,
		sem:      make(chan struct{}, opts.Workers),
		seen:     map[[2]uint64]bool{},
	}
	if st, ok := info.Sys().(*syscall.Stat_t); ok {
		w.dev = st.Dev
	}
	node := &Node{Name: root, Path: root, IsDir: info.IsDir()}
	if node.IsDir {
		w.walkDir(node)
	} else {
		node.Bytes = w.size(info)
	}
	return node, w.errors, nil
}

func (w *walker) fail(path string, err error) {
	w.mu.Lock()
	w.errors = append(w.errors, WalkError{Path: path, Err: err.Error()})
	w.mu.Unlock()
}

// size: allocated bytes, zero for a hard link already counted.
func (w *walker) size(info os.FileInfo) int64 {
	st, ok := info.Sys().(*syscall.Stat_t)
	if !ok {
		return info.Size()
	}
	if st.Nlink > 1 && !info.IsDir() {
		key := [2]uint64{st.Dev, st.Ino}
		w.mu.Lock()
		dup := w.seen[key]
		w.seen[key] = true
		w.mu.Unlock()
		if dup {
			return 0
		}
	}
	bytes := st.Blocks * 512
	w.progress.Files.Add(1)
	w.progress.Bytes.Add(bytes)
	return bytes
}

func (w *walker) walkDir(dir *Node) {
	w.sem <- struct{}{}
	entries, err := os.ReadDir(dir.Path)
	<-w.sem
	if err != nil {
		w.fail(dir.Path, err)
	}
	if info, err := os.Lstat(dir.Path); err == nil {
		dir.Bytes = w.size(info)
	}

	var wg sync.WaitGroup
	for _, e := range entries {
		path := filepath.Join(dir.Path, e.Name())
		info, err := e.Info()
		if err != nil {
			w.fail(path, err)
			continue
		}
		child := &Node{Name: e.Name(), Path: path, Parent: dir, IsDir: info.IsDir()}
		dir.Children = append(dir.Children, child)
		if !child.IsDir {
			child.Bytes = w.size(info)
			continue
		}
		if st, ok := info.Sys().(*syscall.Stat_t); ok && !w.opts.AllMounts && st.Dev != w.dev {
			continue // another filesystem: listed, not entered
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			w.walkDir(child)
		}()
	}
	wg.Wait()

	for _, c := range dir.Children {
		dir.Bytes += c.Bytes
	}
	SortBySize(dir.Children)
}

// SortBySize orders nodes largest first, then by name.
func SortBySize(nodes []*Node) {
	sort.Slice(nodes, func(i, j int) bool {
		if nodes[i].Bytes != nodes[j].Bytes {
			return nodes[i].Bytes > nodes[j].Bytes
		}
		return nodes[i].Name < nodes[j].Name
	})
}

// Remove detaches a node from its parent and subtracts its size up the tree.
func Remove(n *Node) {
	p := n.Parent
	if p == nil {
		return
	}
	for i, c := range p.Children {
		if c == n {
			p.Children = append(p.Children[:i], p.Children[i+1:]...)
			break
		}
	}
	for a := p; a != nil; a = a.Parent {
		a.Bytes -= n.Bytes
	}
	n.Parent = nil
}

// JSONNode is the --json shape (SPEC §9.7).
type JSONNode struct {
	Name     string      `json:"name"`
	Bytes    int64       `json:"bytes"`
	IsDir    bool        `json:"isDir"`
	Children []*JSONNode `json:"children,omitempty"`
}

// ToJSON converts the tree, keeping children down to depth levels.
func ToJSON(n *Node, depth int) *JSONNode {
	j := &JSONNode{Name: n.Name, Bytes: n.Bytes, IsDir: n.IsDir}
	if depth > 0 {
		for _, c := range n.Children {
			j.Children = append(j.Children, ToJSON(c, depth-1))
		}
	}
	return j
}
