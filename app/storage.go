package app

import (
	"context"
	"fmt"
	"io/fs"
	"os"
	"time"
)

// storageCheckTimeout 是 /api/storage 探测的上限：探测是给界面看状态用的，
// 不能把请求拖成几秒，超时就按「不可用」回报。
const storageCheckTimeout = 2 * time.Second

// CheckStorage 在短超时内探测只读数据目录可读、DATA_DIR 可写（收藏元数据）。
// 只读视图没有远程后端，任何读写失败都说明挂载或卷出了问题。
//
// 文件系统的 stat / readdir / write 都不接受 context，超时只能在调用方用 select 实现：
// 探测卡住时请求按不可用返回，后台 goroutine 等挂载恢复后自行结束（数量与探测频率同阶）。
func (a *App) CheckStorage(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, storageCheckTimeout)
	defer cancel()
	if err := ctx.Err(); err != nil {
		return err
	}
	done := make(chan error, 1)
	go func() { done <- a.probeStorage() }()
	select {
	case err := <-done:
		return err
	case <-ctx.Done():
		return fmt.Errorf("storage probe timed out after %s", storageCheckTimeout)
	}
}

// probeStorage 实际做一次读 + 写探测，由 CheckStorage 在超时保护下调用。
func (a *App) probeStorage() error {
	if _, err := fs.Stat(a.files.FS(), "."); err != nil {
		return err
	}
	if _, err := os.ReadDir(a.Config.FilesDir); err != nil {
		return err
	}
	// 写探针用随机名字：并发的 /api/storage 请求不该互相覆盖同一个文件。
	probe, err := os.CreateTemp(a.Config.DataDir, ".storage-*")
	if err != nil {
		return err
	}
	if err := probe.Close(); err != nil {
		return err
	}
	defer os.Remove(probe.Name())
	return nil
}
