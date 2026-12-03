package app

import (
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"sync"
)

// favoritesDirName 是按用户分文件的收藏目录：放在 DATA_DIR 下（可写），不进只读数据目录。
// 每个用户一份 <name>.json，收藏互不可见，也不会互相覆盖。
const favoritesDirName = "favorites"

// favoritesPayload 是单个用户的收藏文件结构：只存用户视角的相对路径列表。
type favoritesPayload struct {
	Paths []string `json:"paths"`
}

// Favorites 是某个用户的收藏路径集合，读写 DATA_DIR/favorites/<name>.json。
// 收藏是前端状态，与只读文件目录解耦：文件被 SMB 侧删掉后记录仍在，
// 读取时自然匹配不到文件、不会出现在「收藏」视图里。
type Favorites struct {
	path  string
	mu    sync.Mutex
	paths map[string]struct{}
}

// openFavorites 读某个用户的收藏文件；文件不存在就是空收藏（新用户不预置空文件）。
func openFavorites(dataDir, name string) (*Favorites, error) {
	favorites := &Favorites{
		path:  filepath.Join(dataDir, favoritesDirName, name+".json"),
		paths: make(map[string]struct{}),
	}
	raw, err := os.ReadFile(favorites.path)
	if errors.Is(err, fs.ErrNotExist) {
		return favorites, nil
	}
	if err != nil {
		return nil, fmt.Errorf("read %s: %w", favorites.path, err)
	}
	var payload favoritesPayload
	if err := json.Unmarshal(raw, &payload); err != nil {
		return nil, fmt.Errorf("parse %s: %w", favorites.path, err)
	}
	for _, item := range payload.Paths {
		if item != "" {
			favorites.paths[item] = struct{}{}
		}
	}
	return favorites, nil
}

// All 返回当前收藏的快照（调用方只读，不要修改返回的 map）。
func (f *Favorites) All() map[string]bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	snapshot := make(map[string]bool, len(f.paths))
	for item := range f.paths {
		snapshot[item] = true
	}
	return snapshot
}

// Toggle 切换一个路径的收藏状态，返回切换后的状态。
// 路径不校验存在性：收藏记录与只读目录解耦，指向不存在文件的记录读取时忽略。
// 先写盘、写成功后再提交内存：写盘失败时接口回 500，内存状态必须保持原样。
func (f *Favorites) Toggle(rel string) (bool, error) {
	if err := validateRelPath(rel); err != nil {
		return false, err
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	next := make(map[string]struct{}, len(f.paths)+1)
	for item := range f.paths {
		next[item] = struct{}{}
	}
	_, existed := next[rel]
	if existed {
		delete(next, rel)
	} else {
		next[rel] = struct{}{}
	}
	if err := f.saveLocked(next); err != nil {
		return false, err
	}
	f.paths = next
	return !existed, nil
}

// saveLocked 原子写 favorites.json：先写临时文件再 rename，避免读到写了一半的文件。
// 调用方必须已持有 f.mu。
func (f *Favorites) saveLocked(paths map[string]struct{}) error {
	sorted := make([]string, 0, len(paths))
	for item := range paths {
		sorted = append(sorted, item)
	}
	sort.Strings(sorted)
	raw, err := json.Marshal(favoritesPayload{Paths: sorted})
	if err != nil {
		return err
	}
	tmp := f.path + ".tmp"
	if err := os.WriteFile(tmp, raw, 0600); err != nil {
		return fmt.Errorf("write %s: %w", tmp, err)
	}
	if err := os.Rename(tmp, f.path); err != nil {
		os.Remove(tmp)
		return fmt.Errorf("rename %s: %w", f.path, err)
	}
	return nil
}
