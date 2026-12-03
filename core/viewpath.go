package core

// reservedRoots 是站点已经占用的一级路径：数据目录里与这些名字重名的目录无法通过
// 页面路由打开，扫描时整棵跳过。第二个返回值表示该名字是否由站点外壳独占 ——
// 是的话页面路由不交给前端应用，路径按产物里的真实文件查找。
var reservedRoots = map[string]bool{
	"api":         true,  // main.go 挂的接口分支
	"s":           true,  // main.go 挂的签名下载分支
	"livez":       true,  // 存活探针
	"readyz":      true,  // 就绪探针
	"auth":        true,  // web.go 的登录页
	"assets":      true,  // web.go 发的构建产物资源
	"favicon.svg": true,  // 构建产物里的固定名字
	"recent":      false, // 前端固定视图
	"favorites":   false, // 前端固定视图
}

// ReservedRoot 判断一级路径名是否已被站点占用：数据目录里的同名目录打不开，扫描时跳过。
func ReservedRoot(name string) bool {
	_, reserved := reservedRoots[name]
	return reserved
}

// SiteExclusiveRoot 判断一级路径名是否由站点外壳独占：是的话页面路由不交给前端应用。
func SiteExclusiveRoot(name string) bool {
	return reservedRoots[name]
}
