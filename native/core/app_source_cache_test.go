package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestClearSourceCacheOnlyDropsUpdatedSource(t *testing.T) {
	base := t.TempDir()
	engine := testDataEngine(t,
		filepath.Join(base, "data"),
		filepath.Join(base, "cache"),
		filepath.Join(base, "downloads"),
	)
	engine.catalogs = map[string][]LibraryDrama{
		"alpha":                     {{ID: "alpha:1", Source: "alpha", Title: "旧目录"}},
		"alpha|hot":                 {{ID: "alpha:2", Source: "alpha", Title: "旧分类"}},
		"alpha|recommendation:home": {{ID: "alpha:3", Source: "alpha", Title: "旧推荐"}},
		"beta":                      {{ID: "beta:1", Source: "beta", Title: "保留目录"}},
	}
	engine.catalogIndex = map[string]map[string]int{
		"alpha": {"alpha:1": 0},
		"beta":  {"beta:1": 0},
	}
	engine.catalogStates = map[string]nativeCatalogState{
		"alpha":     {Page: 2, HasMore: true},
		"alpha|hot": {Page: 1, HasMore: false},
		"beta":      {Page: 3, HasMore: true},
	}
	engine.categoryOptions = map[string][]Category{
		"alpha": {{ID: "old", Name: "旧分类"}},
		"beta":  {{ID: "keep", Name: "保留分类"}},
	}
	engine.categoryVersions = map[string]string{"alpha": "1.0.0", "beta": "1.0.0"}
	engine.recommendations = map[string]nativeRecommendationState{
		"alpha|recommendation:home": {Page: 1},
		"beta|recommendation:home":  {Page: 2},
	}
	engine.providerStates = map[string]json.RawMessage{
		"alpha": json.RawMessage(`{"page":1}`),
		"beta":  json.RawMessage(`{"page":2}`),
	}
	engine.searchCache = map[string]nativeSearchEntry{
		"alpha:1": {title: "旧目录", text: "旧目录"},
		"beta:1":  {title: "保留目录", text: "保留目录"},
	}

	if err := engine.clearSourceCache("alpha"); err != nil {
		t.Fatal(err)
	}

	for key := range engine.catalogs {
		if nativeBaseSource(key) == "alpha" {
			t.Fatalf("内存剧库仍残留 alpha 缓存键 %q", key)
		}
	}
	for key := range engine.catalogStates {
		if nativeBaseSource(key) == "alpha" {
			t.Fatalf("内存剧库状态仍残留 alpha 缓存键 %q", key)
		}
	}
	for key := range engine.recommendations {
		if nativeBaseSource(key) == "alpha" {
			t.Fatalf("内存推荐仍残留 alpha 缓存键 %q", key)
		}
	}
	if _, ok := engine.categoryOptions["alpha"]; ok {
		t.Fatal("alpha 分类缓存未删除")
	}
	if _, ok := engine.categoryVersions["alpha"]; ok {
		t.Fatal("alpha 分类版本缓存未删除")
	}
	if _, ok := engine.providerStates["alpha"]; ok {
		t.Fatal("alpha 提供者状态未删除")
	}
	if len(engine.searchCache) != 0 {
		t.Fatal("搜索文本缓存未清空")
	}
	if len(engine.catalogs["beta"]) != 1 || engine.categoryOptions["beta"][0].ID != "keep" {
		t.Fatal("其他站源缓存不应被清理")
	}
	if _, ok := engine.catalogIndex["alpha"]; ok {
		t.Fatal("alpha 剧库索引未失效")
	}
	if _, ok := engine.catalogIndex["beta"]; !ok {
		t.Fatal("其他站源剧库索引不应被清理")
	}

	var disk nativeCatalogDisk
	body, err := os.ReadFile(filepath.Join(engine.cacheDirectory, "catalogs.json"))
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(body, &disk); err != nil {
		t.Fatal(err)
	}
	for key := range disk.Catalogs {
		if nativeBaseSource(key) == "alpha" {
			t.Fatalf("落盘剧库仍残留 alpha 缓存键 %q", key)
		}
	}
	for key := range disk.States {
		if nativeBaseSource(key) == "alpha" {
			t.Fatalf("落盘状态仍残留 alpha 缓存键 %q", key)
		}
	}
	if _, ok := disk.Categories["alpha"]; ok {
		t.Fatal("落盘分类仍残留 alpha")
	}
	if _, ok := disk.Recommendations["alpha|recommendation:home"]; ok {
		t.Fatal("落盘推荐仍残留 alpha")
	}
	if len(disk.Catalogs["beta"]) != 1 || disk.CategoryVersions["beta"] != "1.0.0" {
		t.Fatal("落盘时误删了其他站源缓存")
	}

	var states map[string]json.RawMessage
	stateBody, err := os.ReadFile(filepath.Join(engine.directory, nativeProviderStatesFile))
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(stateBody, &states); err != nil {
		t.Fatal(err)
	}
	if _, ok := states["alpha"]; ok {
		t.Fatal("落盘提供者状态仍残留 alpha")
	}
	if _, ok := states["beta"]; !ok {
		t.Fatal("落盘时误删了其他站源提供者状态")
	}
}
