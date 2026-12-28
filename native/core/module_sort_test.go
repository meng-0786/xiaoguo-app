package core

import (
	"context"
	"testing"
)

func TestJSProviderPassesOptionalSortAndKeepsLegacyCall(t *testing.T) {
	directory := writeTestModule(t, `{"id":"sorttest","name":"排序测试","version":"1.0.0","runtime":"js","api":1,"adult":false,"hosts":["example.invalid"]}`, `
module.exports = {
  categories() { return [{id:"tag", name:"标签", sorts:[{id:"hot",name:"热度最高"}]}]; },
  catalogPage(page, category, sort) {
    return {items:[{id:host.dramaId(category+"-"+sort), title:(sort||"legacy")+"-"+page}], hasMore:false};
  },
};`)
	module, err := readModule(directory)
	if err != nil {
		t.Fatal(err)
	}
	p := module.provider(&moduleTestHost{})
	if _, ok := providerAs[SortedCatalogProvider](p); ok {
		t.Fatal("test module intentionally declares no extra capability")
	}
	if _, ok := sortedCatalogProvider(p); !ok {
		t.Fatal("sorting extension must not be gated by manifest capability")
	}
	categories, err := p.Categories(context.Background(), false)
	if err != nil || len(categories) != 1 || len(categories[0].Sorts) != 1 || categories[0].Sorts[0].ID != "hot" {
		t.Fatalf("categories = %+v, err = %v", categories, err)
	}
	sorted, ok := p.(SortedCatalogProvider)
	if !ok {
		t.Fatal("jsProvider must implement SortedCatalogProvider")
	}
	items, _, err := sorted.CatalogPageSorted(context.Background(), 1, "tag", "hot")
	if err != nil || len(items) != 1 || items[0].Title != "hot-1" {
		t.Fatalf("sorted page = %+v, err = %v", items, err)
	}
	legacy, _, err := p.CatalogPage(context.Background(), 2, "tag")
	if err != nil || len(legacy) != 1 || legacy[0].Title != "legacy-2" {
		t.Fatalf("legacy page = %+v, err = %v", legacy, err)
	}
	if nativeCatalogKey("tangxin", "83", "hot") == nativeCatalogKey("tangxin", "83", "new") {
		t.Fatal("sort must be part of catalog cache key")
	}
}
