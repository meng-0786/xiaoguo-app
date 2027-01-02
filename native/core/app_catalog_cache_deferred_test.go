package core

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestDeferredCatalogSaveUpdatesMemoryBeforeEventuallyWritingDisk(t *testing.T) {
	base := t.TempDir()
	engine := testDataEngine(t,
		filepath.Join(base, "data"),
		filepath.Join(base, "cache"),
		filepath.Join(base, "downloads"),
	)
	engine.catalogs = map[string][]LibraryDrama{}
	engine.catalogStates = map[string]nativeCatalogState{}
	engine.downloader = &Downloader{}
	defer engine.cancelPendingCatalogFlush()

	result := nativeCatalogResult{
		Items:   []LibraryDrama{{ID: "alpha:1", Source: "alpha", Title: "新剧"}},
		Page:    1,
		HasMore: true,
	}
	engine.saveCatalogCacheDeferred("alpha", &result)

	// 读路径不等整份快照写盘：内存马上命中刚抓到的结果。
	if cached := engine.nativeCached("alpha"); len(cached.Items) != 1 || !cached.Fresh {
		t.Fatalf("memory cache not primed immediately: items=%d fresh=%v", len(cached.Items), cached.Fresh)
	}

	// 400ms 合并快照在后台落盘；轮询等它完成，不要求返回时磁盘已经写好。
	path := filepath.Join(engine.cacheDirectory, "catalogs.json")
	deadline := time.Now().Add(3 * time.Second)
	for {
		if body, err := os.ReadFile(path); err == nil && strings.Contains(string(body), "alpha:1") {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("deferred catalog snapshot did not reach disk")
		}
		time.Sleep(20 * time.Millisecond)
	}
}

func TestSyncCatalogSaveStillWritesBeforeReturning(t *testing.T) {
	base := t.TempDir()
	engine := testDataEngine(t,
		filepath.Join(base, "data"),
		filepath.Join(base, "cache"),
		filepath.Join(base, "downloads"),
	)
	engine.catalogs = map[string][]LibraryDrama{}
	engine.catalogStates = map[string]nativeCatalogState{}
	engine.downloader = &Downloader{}
	result := nativeCatalogResult{
		Items: []LibraryDrama{{ID: "beta:1", Source: "beta", Title: "立即保存"}},
		Page:  1,
	}
	if err := engine.saveCatalogCache("beta", &result); err != nil {
		t.Fatal(err)
	}
	body, err := os.ReadFile(filepath.Join(engine.cacheDirectory, "catalogs.json"))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(body), "beta:1") {
		t.Fatalf("sync save did not write immediately: %s", body)
	}
}
