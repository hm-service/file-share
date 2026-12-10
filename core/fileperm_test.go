package core

import (
	"path/filepath"
	"testing"
)

func TestTightenPermMissingPathIsFine(t *testing.T) {
	if err := TightenPerm(filepath.Join(t.TempDir(), "absent"), DataDirPerm); err != nil {
		t.Errorf("路径不存在时 TightenPerm 不该报错: %v", err)
	}
}
