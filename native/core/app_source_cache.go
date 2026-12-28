package core

import "errors"

// clearSourceCache 淘汰一个站源的全部剧库内存缓存，并把淘汰后的快照写回
// catalogs.json。模块更新会改变分类、目录、推荐或榜单结构，旧脚本返回的
// 内容不能再留给新版本使用；其他站源的剧库缓存、封面、追剧和下载不受影响。
func (engine *nativeEngine) clearSourceCache(source string) error {
	source = canonicalProviderSource(source)
	if source == "" {
		return errors.New("站源无效")
	}
	engine.mu.Lock()
	for key := range engine.catalogs {
		if nativeBaseSource(key) != source {
			continue
		}
		delete(engine.catalogs, key)
		engine.invalidateCatalogIndexLocked(key)
	}
	for key := range engine.catalogStates {
		if nativeBaseSource(key) == source {
			delete(engine.catalogStates, key)
		}
	}
	for key := range engine.recommendations {
		if nativeBaseSource(key) == source {
			delete(engine.recommendations, key)
		}
	}
	delete(engine.categoryOptions, source)
	delete(engine.categoryVersions, source)
	clear(engine.authorProfiles)
	clear(engine.authorPages)
	delete(engine.providerStates, source)
	snapshot := engine.snapshotCatalogDiskLocked()
	engine.mu.Unlock()

	// 搜索文本缓存只有几 MB 上限；清掉避免残留旧脚本上次填写的标题/分类。
	engine.searchCacheMu.Lock()
	clear(engine.searchCache)
	engine.searchCacheMu.Unlock()

	return engine.writeCatalogSnapshot(snapshot)
}
