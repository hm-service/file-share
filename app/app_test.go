package app

import (
	"os"
	"path/filepath"
	"testing"
)

// 旧布局只提示、不迁移：启动检测要把命中的旧文件/目录全部列出来。
func TestWarnLegacyLayout(t *testing.T) {
	dataDir := t.TempDir()
	for _, name := range []string{"favorites.json", "files.db"} {
		if err := os.WriteFile(filepath.Join(dataDir, name), []byte("{}"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.MkdirAll(filepath.Join(dataDir, "blobs"), 0o700); err != nil {
		t.Fatal(err)
	}

	found := warnLegacyLayout(dataDir)
	if len(found) != 3 {
		t.Fatalf("warnLegacyLayout() 命中 %v，想要 3 项", found)
	}
	seen := make(map[string]bool, len(found))
	for _, path := range found {
		seen[path] = true
	}
	for _, name := range []string{"favorites.json", "files.db", "blobs"} {
		if !seen[filepath.Join(dataDir, name)] {
			t.Errorf("没检测到旧布局 %q：%v", name, found)
		}
	}
}
