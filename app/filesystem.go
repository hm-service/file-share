package app

import (
	"errors"
	"fmt"
	"io/fs"
	"log/slog"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"

	"file-share/core"
)

// 只读数据目录上的错误：调用方把它们翻译成 404 / 400。
var (
	// ErrNotFound 表示请求的文件在只读目录里不存在（或不是普通文件）。
	ErrNotFound = errors.New("file not found")
	// ErrInvalidPath 表示相对路径不合法：绝对路径、包含 .. / 空段。
	ErrInvalidPath = errors.New("invalid path")
)

// File 是只读目录里的一条文件记录，字段与前端 FileItem 对齐。
type File struct {
	// ID 是相对数据根目录的路径（"软件/安卓应用/x.apk"），同时用作下载与分享的标识。
	ID         string `json:"id"`
	Filename   string `json:"filename"`
	GroupPath  string `json:"group_path"` // 父目录相对路径；根目录直属文件为空串
	Size       int64  `json:"size"`
	CreatedAt  int64  `json:"created_at"` // 文件修改时间（unix 秒）
	IsFavorite bool   `json:"is_favorite"`
}

// Group 是只读目录里的一条目录记录。
type Group struct {
	Path   string `json:"path"`
	Parent string `json:"parent"` // 顶级目录为空串
	Name   string `json:"name"`
}

// scan 递归扫描数据目录并按用户的可见范围过滤：目录即分组，普通文件即文件记录。
//
// 规则：
//   - 点开头的文件 / 目录与其他数据一样展示（不做隐藏处理）；
//   - 符号链接与设备等非常规文件跳过（只读视图不跟随链接，避免逃出数据目录）；
//   - 目录深度不限制（SMB 那边怎么组织就怎么展示）；
//   - 与站点路径冲突、或站点无法路由的名字跳过（见 viewBlocked）；
//   - 不可读或扫描中途消失的条目跳过并记 WARN，不让一个坏节点拖垮整个列表；
//   - 排序：分组按（父路径、名称）排序，文件按（分组路径、名称）排序，名称比较忽略大小写。
func (a *App) scan(user User) (Snapshot, error) {
	var snap Snapshot
	err := fs.WalkDir(a.files.FS(), ".", func(p string, d fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			// 数据目录是只读挂载（SMB / NFS）：单目录不可读、或扫描途中有条目被删掉
			// 都不该让整个视图失败，跳过这一支并留下可诊断的 WARN。
			if errors.Is(walkErr, fs.ErrPermission) || errors.Is(walkErr, fs.ErrNotExist) {
				slog.Warn("skip unreadable path", slog.String("path", p), slog.Any("error", walkErr))
				if d != nil && d.IsDir() {
					// 目录元数据能读到、内容读不了：列出一个永远空的目录没有意义，一并去掉。
					dropGroup(&snap, strings.TrimPrefix(filepath.ToSlash(p), "./"))
					return fs.SkipDir
				}
				return nil
			}
			return walkErr
		}
		if p == "." {
			return nil
		}
		name := d.Name()
		rel := strings.TrimPrefix(filepath.ToSlash(p), "./")
		// 不可见路径整棵跳过：不可访问的目录与文件从不进入列表，用户视角里不存在。
		// 祖先链由 User.Visible 保留，用户仍能看到自己处在哪一层。
		if !user.Visible(rel) {
			if d.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		// 站点路由与路径校验注定访问不到的名字不进入列表：列出来也点不开。
		if blocked, skipDir := viewBlocked(rel, d); blocked {
			if skipDir {
				return fs.SkipDir
			}
			return nil
		}
		parent := path.Dir(rel)
		if parent == "." {
			parent = ""
		}
		if d.IsDir() {
			snap.Groups = append(snap.Groups, Group{Path: rel, Parent: parent, Name: name})
			return nil
		}
		if !d.Type().IsRegular() {
			return nil
		}
		info, err := d.Info()
		if err != nil {
			if errors.Is(err, fs.ErrNotExist) {
				slog.Warn("skip vanished file", slog.String("path", rel), slog.Any("error", err))
				return nil
			}
			return fmt.Errorf("stat %q: %w", rel, err)
		}
		snap.Files = append(snap.Files, File{
			ID:        rel,
			Filename:  name,
			GroupPath: parent,
			Size:      info.Size(),
			CreatedAt: info.ModTime().Unix(),
		})
		return nil
	})
	if err != nil {
		return Snapshot{}, err
	}
	sort.Slice(snap.Groups, func(i, j int) bool {
		if snap.Groups[i].Parent != snap.Groups[j].Parent {
			return snap.Groups[i].Parent < snap.Groups[j].Parent
		}
		return lessName(snap.Groups[i].Name, snap.Groups[j].Name)
	})
	sort.Slice(snap.Files, func(i, j int) bool {
		if snap.Files[i].GroupPath != snap.Files[j].GroupPath {
			return snap.Files[i].GroupPath < snap.Files[j].GroupPath
		}
		return lessName(snap.Files[i].Filename, snap.Files[j].Filename)
	})
	return snap, nil
}

// dropGroup 从已收集的分组里去掉一个目录，用于目录内容不可读的情况。
func dropGroup(snap *Snapshot, rel string) {
	for i := range snap.Groups {
		if snap.Groups[i].Path == rel {
			snap.Groups = append(snap.Groups[:i], snap.Groups[i+1:]...)
			return
		}
	}
}

// viewBlocked 判断一条扫描结果是否注定无法通过站点访问：
//   - 一级目录与站点保留路径重名（api / s / recent / favorites 之类，见 core.ReservedRoot）；
//   - 目录名以 .html 结尾：页面路由不认这种路径段，整棵子树都打不开；
//   - 名字里带反斜杠：页面路由与下载路径校验都拒绝。
//
// 第二个返回值表示是否整棵子树跳过（目录）。
func viewBlocked(rel string, d fs.DirEntry) (blocked, skipDir bool) {
	if strings.ContainsRune(rel, '\\') {
		return true, d.IsDir()
	}
	if !d.IsDir() {
		return false, false
	}
	if strings.HasSuffix(d.Name(), ".html") {
		return true, true
	}
	if segments := strings.Split(rel, "/"); len(segments) == 1 && core.ReservedRoot(segments[0]) {
		return true, true
	}
	return false, false
}

// lessName 按大小写不敏感比较名称，忽略大小写后仍相同就退回逐字节比较，保证顺序稳定。
func lessName(a, b string) bool {
	lowerA, lowerB := strings.ToLower(a), strings.ToLower(b)
	if lowerA != lowerB {
		return lowerA < lowerB
	}
	return a < b
}

// validateRelPath 校验外部传入的相对路径：拒绝绝对路径、反斜杠、空段与 "." / ".."。
// 点开头的文件与目录是普通数据（不再隐藏），只有 "." / ".." 这两个特殊段被拒绝。
func validateRelPath(rel string) error {
	if rel == "" || rel == "." {
		return ErrInvalidPath
	}
	if filepath.IsAbs(rel) || strings.HasPrefix(rel, "/") {
		return ErrInvalidPath
	}
	if strings.ContainsRune(rel, '\\') {
		return ErrInvalidPath
	}
	for _, segment := range strings.Split(rel, "/") {
		if segment == "" || segment == "." || segment == ".." {
			return ErrInvalidPath
		}
	}
	return nil
}

// openFile 在数据目录根下打开一个相对路径的只读文件句柄。
//
// 路径上每一段都先 Lstat：os.Root 只阻止逃出数据目录，但仍会跟随数据目录内部的符号链接。
// 若 /目录A/链接 指向 /目录B，只做前缀校验就放行会绕过可见范围，所以段级符号链接一律拒绝。
func openFile(root *os.Root, rel string) (*os.File, fs.FileInfo, error) {
	if err := validateRelPath(rel); err != nil {
		return nil, nil, err
	}
	segments := strings.Split(rel, "/")
	prefix := ""
	for index, segment := range segments {
		prefix = path.Join(prefix, segment)
		info, err := root.Lstat(filepath.FromSlash(prefix))
		if err != nil {
			return nil, nil, translateFileError(err)
		}
		if info.Mode()&fs.ModeSymlink != 0 {
			return nil, nil, ErrNotFound
		}
		if index < len(segments)-1 && !info.IsDir() {
			return nil, nil, ErrNotFound
		}
	}
	name := filepath.FromSlash(rel)
	file, err := root.Open(name)
	if err != nil {
		return nil, nil, translateFileError(err)
	}
	info, err := file.Stat()
	if err != nil {
		file.Close()
		return nil, nil, err
	}
	if !info.Mode().IsRegular() {
		file.Close()
		return nil, nil, ErrNotFound
	}
	return file, info, nil
}

// translateFileError 把底层文件错误收缩成对外两类：不存在 / 其余原样返回。
func translateFileError(err error) error {
	if errors.Is(err, fs.ErrNotExist) {
		return ErrNotFound
	}
	return err
}

// resolveAccess 校验一条可见范围并返回它（已规范化）。
//
// 大小写敏感：配置里写 /DOCS 就只认 /DOCS，实际目录是 /Docs 时启动直接失败，
// 不替用户猜大小写。路径上每一段都必须是真实目录、不是符号链接 —— 段级链接会让
// 「前缀匹配」指向别处，可见范围是访问边界，配错就该拒绝启动。
func resolveAccess(files *os.Root, access string) (string, error) {
	rel := strings.TrimPrefix(access, "/")
	if rel == "" {
		return "/", nil
	}
	prefix := ""
	for _, segment := range strings.Split(rel, "/") {
		prefix = path.Join(prefix, segment)
		info, err := files.Lstat(filepath.FromSlash(prefix))
		if err != nil {
			return "", fmt.Errorf("access %q: %q not found", access, prefix)
		}
		if info.Mode()&fs.ModeSymlink != 0 {
			return "", fmt.Errorf("access %q: %q is a symbolic link", access, prefix)
		}
		if !info.IsDir() {
			return "", fmt.Errorf("access %q: %q is not a directory", access, prefix)
		}
	}
	return access, nil
}
