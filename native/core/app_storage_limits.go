package core

import (
	"math"
	"os"
	"path/filepath"
	"sort"
	"time"
)

const (
	// cacheTrimInterval 限制全目录扫描的频率；缓存写入本身（封面 LRU）会
	// 实时守住上限，全目录扫描只是兜底目录里其它缓存文件的增长。
	cacheTrimInterval = time.Minute
)

// setStorageLimits 由 Dart 在启动和设置变化时调用（单位 MB，0 = 无上限）。
func (engine *nativeEngine) setStorageLimits(cacheLimitMB, logLimitMB int) {
	if cacheLimitMB < 0 {
		cacheLimitMB = 0
	}
	if logLimitMB < 0 {
		logLimitMB = 0
	}
	limit := int64(cacheLimitMB) * 1024 * 1024
	engine.cacheLimitBytes.Store(limit)
	if engine.downloader != nil && engine.downloader.diagnostics != nil {
		engine.downloader.diagnostics.setLimitMB(logLimitMB)
	}
	if engine.covers == nil {
		return
	}
	if limit <= 0 {
		// 无上限：放开封面缓存原来的 256MB 默认限制。
		engine.covers.mu.Lock()
		engine.covers.limit = math.MaxInt64
		engine.covers.mu.Unlock()
	} else {
		engine.trimCacheTo(limit)
	}
	engine.lastCacheTrim.Store(time.Now().UnixNano())
}

// maybeTrimCache 在引擎请求的空闲间隙低频兜底检查一次缓存总大小。
func (engine *nativeEngine) maybeTrimCache() {
	limit := engine.cacheLimitBytes.Load()
	if limit <= 0 {
		return
	}
	now := time.Now().UnixNano()
	last := engine.lastCacheTrim.Load()
	if now-last < int64(cacheTrimInterval) {
		return
	}
	if !engine.lastCacheTrim.CompareAndSwap(last, now) {
		return
	}
	engine.trimCacheTo(limit)
}

// trimCacheTo 把 cacheDirectory 总大小压到 limit 以内。封面缓存走自己的
// LRU（按最近使用时间淘汰，删文件前会同步清理内存索引）；其它缓存文件
// 按修改时间从旧到新删。
func (engine *nativeEngine) trimCacheTo(limit int64) {
	if engine == nil || engine.covers == nil || engine.cacheDirectory == "" || limit <= 0 {
		return
	}
	covers := engine.covers
	covers.mu.RLock()
	coverSize := covers.size
	covers.mu.RUnlock()
	total := nativeTreeSize(engine.cacheDirectory)
	other := total - coverSize
	if other < 0 {
		other = 0
	}
	coverLimit := limit - other
	if coverLimit < 0 {
		coverLimit = 0
	}
	covers.mu.Lock()
	covers.limit = coverLimit
	evicted := covers.collectPruneLocked("")
	covers.mu.Unlock()
	covers.removeFiles(evicted)
	if nativeTreeSize(engine.cacheDirectory) > limit {
		engine.evictOldestCacheFiles(limit)
	}
}

type nativeCacheFile struct {
	path    string
	size    int64
	modTime time.Time
}

func (engine *nativeEngine) evictOldestCacheFiles(limit int64) {
	coversDir := filepath.Join(engine.cacheDirectory, "covers-v1")
	var files []nativeCacheFile
	_ = filepath.Walk(engine.cacheDirectory, func(path string, info os.FileInfo, err error) error {
		if err != nil {
			return nil
		}
		if info.IsDir() {
			if filepath.Clean(path) == filepath.Clean(coversDir) {
				return filepath.SkipDir
			}
			return nil
		}
		files = append(files, nativeCacheFile{path: path, size: info.Size(), modTime: info.ModTime()})
		return nil
	})
	sort.Slice(files, func(i, j int) bool { return files[i].modTime.Before(files[j].modTime) })
	total := nativeTreeSize(engine.cacheDirectory)
	for _, file := range files {
		if total <= limit {
			break
		}
		if err := os.Remove(file.path); err == nil {
			total -= file.size
		}
	}
}
