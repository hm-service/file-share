package core

// 数据目录与其中文件的权限约定：数据目录只有属主能进，用户表与收藏只有属主能读写。
// 这套约定只对 POSIX 平台有意义；Windows 没有对应语义，实现在 fileperm_windows.go 里退化。
const (
	DataDirPerm = 0o700
	SecretPerm  = 0o600
)
