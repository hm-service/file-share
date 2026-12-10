//go:build windows

package core

import (
	"os"
	"path/filepath"
	"testing"
)

// Windows 没有 POSIX 权限位：TightenPerm 是空操作，CheckPerm 只要求路径存在。
func TestPermIsExistenceCheckOnWindows(t *testing.T) {
	dir := t.TempDir()
	if err := TightenPerm(dir, DataDirPerm); err != nil {
		t.Fatalf("TightenPerm() 报错: %v", err)
	}
	if err := CheckPerm(dir, DataDirPerm); err != nil {
		t.Errorf("存在的目录应当通过 CheckPerm: %v", err)
	}

	file := filepath.Join(dir, "secret")
	if err := os.WriteFile(file, []byte("x"), 0o644); err != nil {
		t.Fatalf("准备文件失败: %v", err)
	}
	if err := TightenPerm(file, SecretPerm); err != nil {
		t.Fatalf("TightenPerm() 报错: %v", err)
	}
	if err := CheckPerm(file, SecretPerm); err != nil {
		t.Errorf("存在的文件应当通过 CheckPerm: %v", err)
	}
	if err := CheckPerm(filepath.Join(dir, "absent"), DataDirPerm); err == nil {
		t.Error("路径不存在时 CheckPerm 应当报错")
	}
}
