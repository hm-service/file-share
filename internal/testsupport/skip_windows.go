//go:build windows

package testsupport

import (
	"os"
	"testing"
)

// SkipPOSIX 跳过依赖 POSIX 语义的用例：Windows 没有权限位，chmod 也无法注入失败。
func SkipPOSIX(t *testing.T, reason string) {
	t.Helper()
	t.Skip("Windows 上无法验证：" + reason)
}

// RequireFilePerm 在 Windows 上只确认文件存在，没有可比较的权限位。
func RequireFilePerm(t *testing.T, path string, _ os.FileMode) {
	t.Helper()
	if _, err := os.Stat(path); err != nil {
		t.Fatal(err)
	}
}
