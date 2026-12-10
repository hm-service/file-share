//go:build windows

package core

import (
	"io/fs"
	"os"
)

// TightenPerm 在 Windows 上不做任何事：NTFS 没有 POSIX 权限位，
// os.Chmod 只能切换只读标记，收紧到 0700 没有意义。路径不存在也无所谓。
func TightenPerm(path string, mode fs.FileMode) error {
	return nil
}

// CheckPerm 在 Windows 上只确认路径存在：没有可比较的权限位，
// 数据目录是否可写由 /readyz 里的临时文件探针负责。
func CheckPerm(path string, mode fs.FileMode) error {
	_, err := os.Stat(path)
	return err
}
