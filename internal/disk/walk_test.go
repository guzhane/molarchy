package disk

import (
	"os"
	"path/filepath"
	"testing"
)

func write(t *testing.T, path string, kib int) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	data := make([]byte, kib*1024)
	for i := range data {
		data[i] = byte(i*7 + 3) // not all zeros, so nothing is sparse
	}
	if err := os.WriteFile(path, data, 0o644); err != nil {
		t.Fatal(err)
	}
}

func find(n *Node, name string) *Node {
	for _, c := range n.Children {
		if c.Name == name {
			return c
		}
	}
	return nil
}

func TestWalkSizesAndSorts(t *testing.T) {
	root := t.TempDir()
	write(t, filepath.Join(root, "big", "a"), 64)
	write(t, filepath.Join(root, "big", "b"), 64)
	write(t, filepath.Join(root, "small", "c"), 8)
	write(t, filepath.Join(root, "file"), 16)

	tree, errs, err := Walk(root, Options{}, nil)
	if err != nil || len(errs) != 0 {
		t.Fatalf("walk: %v %v", err, errs)
	}
	if got := tree.Children[0].Name; got != "big" {
		t.Errorf("largest first: got %q", got)
	}
	big := find(tree, "big")
	if big.Bytes < 128*1024 {
		t.Errorf("big = %d, want at least 128 KiB", big.Bytes)
	}
	var sum int64
	for _, c := range tree.Children {
		sum += c.Bytes
	}
	if tree.Bytes < sum {
		t.Errorf("root %d smaller than children %d", tree.Bytes, sum)
	}
}

func TestHardLinksCountOnce(t *testing.T) {
	root := t.TempDir()
	write(t, filepath.Join(root, "a", "data"), 64)
	if err := os.MkdirAll(filepath.Join(root, "b"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Link(filepath.Join(root, "a", "data"), filepath.Join(root, "b", "data")); err != nil {
		t.Skip("hard links unsupported here")
	}
	tree, _, _ := Walk(root, Options{}, nil)
	a, b := find(tree, "a"), find(tree, "b")
	if (a.Bytes > 32*1024) == (b.Bytes > 32*1024) {
		t.Errorf("exactly one side should carry the data: a=%d b=%d", a.Bytes, b.Bytes)
	}
}

func TestSymlinksAreNotFollowed(t *testing.T) {
	root := t.TempDir()
	outside := t.TempDir()
	write(t, filepath.Join(outside, "huge"), 256)
	if err := os.Symlink(outside, filepath.Join(root, "link")); err != nil {
		t.Fatal(err)
	}
	tree, _, _ := Walk(root, Options{}, nil)
	if tree.Bytes > 64*1024 {
		t.Errorf("followed a symlink: %d bytes", tree.Bytes)
	}
}

func TestUnreadableDirIsReportedNotFatal(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root reads everything")
	}
	root := t.TempDir()
	write(t, filepath.Join(root, "locked", "x"), 8)
	if err := os.Chmod(filepath.Join(root, "locked"), 0); err != nil {
		t.Fatal(err)
	}
	defer os.Chmod(filepath.Join(root, "locked"), 0o755)
	_, errs, err := Walk(root, Options{}, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(errs) != 1 {
		t.Errorf("errors = %v, want one", errs)
	}
}

func TestRemoveUpdatesAncestors(t *testing.T) {
	root := t.TempDir()
	write(t, filepath.Join(root, "d", "e", "f"), 32)
	write(t, filepath.Join(root, "keep"), 8)
	tree, _, _ := Walk(root, Options{}, nil)
	d := find(tree, "d")
	e := find(d, "e")
	before := tree.Bytes
	Remove(e)
	if tree.Bytes != before-e.Bytes || find(d, "e") != nil {
		t.Errorf("remove did not propagate: %d -> %d", before, tree.Bytes)
	}
}

func TestToJSONDepth(t *testing.T) {
	root := t.TempDir()
	write(t, filepath.Join(root, "a", "b", "c", "d"), 4)
	tree, _, _ := Walk(root, Options{}, nil)
	j := ToJSON(tree, 2)
	if len(j.Children) != 1 || len(j.Children[0].Children) != 1 || j.Children[0].Children[0].Children != nil {
		t.Errorf("depth 2 not respected: %+v", j)
	}
}
