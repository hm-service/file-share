//go:build !windows

// Package testsupport 放测试用的平台辅助：项目以 Linux 为运行目标，
// 依赖 POSIX 权限位、chmod 失败注入与大小写敏感文件系统的用例只在非 Windows 平台执行。
package testsupport

import (
	"os"
	"testing"
)

// SkipPOSIX 在非 Windows 平台不跳过任何用例。
func SkipPOSIX(t *testing.T, _ string) {}

// RequireFilePerm 断言文件的权限位与非 Windows 平台一致。
func RequireFilePerm(t *testing.T, path string, want os.FileMode) {
	t.Helper()
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != want {
		t.Errorf("%s 权限 = %04o，想要 %04o", path, info.Mode().Perm(), want)
	}
}
