package core

import (
	"context"
	"errors"
	"strings"
)

// 通用发现能力（2026-12-30）：
//   - tags 能力：tags() -> {items:[{id,name,count?}]}；tagVideos(tag,page) -> {items,hasMore}；
//     可选 hotTags() -> {items:[{id,name}]}。
//   - searchHot 能力：hotVideos() -> {items:[Drama]}。
//   - authors 能力：authorList(page, query) -> {items:[{id,name,avatar?,count?}], hasMore}。
//
// 这些能力全部由模块声明/提供，App 不按模块 id 写死。
type CatalogTag struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Count int    `json:"count,omitempty"`
}

type NativeTagList struct {
	Items []CatalogTag `json:"items"`
}

type NativeAuthorSummary struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Avatar string `json:"avatar,omitempty"`
	Count  int    `json:"count,omitempty"`
}

type NativeAuthorListPage struct {
	Items   []NativeAuthorSummary `json:"items"`
	HasMore bool                  `json:"hasMore"`
	Total   int                   `json:"total,omitempty"`
}

type NativeDramaList struct {
	Items []Drama `json:"items"`
}

type TagProvider interface {
	Tags(ctx context.Context) ([]CatalogTag, error)
	TagVideos(ctx context.Context, tag string, page int) ([]Drama, bool, error)
}

type HotTagProvider interface {
	HotTags(ctx context.Context) ([]CatalogTag, error)
}

type SearchHotProvider interface {
	HotVideos(ctx context.Context) ([]Drama, error)
}

type AuthorDirectoryProvider interface {
	AuthorList(ctx context.Context, page int, query string) ([]NativeAuthorSummary, bool, int, error)
}

func cleanCatalogTags(items []CatalogTag) []CatalogTag {
	out := make([]CatalogTag, 0, len(items))
	seen := map[string]bool{}
	for _, item := range items {
		id := strings.TrimSpace(item.ID)
		name := strings.TrimSpace(item.Name)
		if id == "" {
			id = name
		}
		if name == "" {
			name = id
		}
		if id == "" || seen[id] {
			continue
		}
		seen[id] = true
		item.ID, item.Name = id, name
		out = append(out, item)
	}
	return out
}

func cleanAuthorSummaries(items []NativeAuthorSummary) []NativeAuthorSummary {
	out := make([]NativeAuthorSummary, 0, len(items))
	seen := map[string]bool{}
	for _, item := range items {
		id := strings.TrimSpace(item.ID)
		name := strings.TrimSpace(item.Name)
		if id == "" {
			id = name
		}
		if name == "" {
			name = id
		}
		if id == "" || len(id) > 256 || seen[id] {
			continue
		}
		seen[id] = true
		item.ID, item.Name = id, name
		item.Avatar = strings.TrimSpace(item.Avatar)
		out = append(out, item)
	}
	return out
}

func (p *jsProvider) Tags(ctx context.Context) ([]CatalogTag, error) {
	var result NativeTagList
	if err := p.call(ctx, "tags", &result); err != nil {
		return nil, err
	}
	return cleanCatalogTags(result.Items), nil
}

func (p *jsProvider) TagVideos(ctx context.Context, tag string, page int) ([]Drama, bool, error) {
	var result jsDramaPage
	if err := p.call(ctx, "tagVideos", &result, tag, page); err != nil {
		return nil, false, err
	}
	return result.Items, result.HasMore, nil
}

func (p *jsProvider) HotTags(ctx context.Context) ([]CatalogTag, error) {
	var result NativeTagList
	if err := p.call(ctx, "hotTags", &result); err != nil {
		return nil, err
	}
	return cleanCatalogTags(result.Items), nil
}

func (p *jsProvider) HotVideos(ctx context.Context) ([]Drama, error) {
	var result NativeDramaList
	if err := p.call(ctx, "hotVideos", &result); err != nil {
		return nil, err
	}
	return result.Items, nil
}

func (p *jsProvider) AuthorList(ctx context.Context, page int, query string) ([]NativeAuthorSummary, bool, int, error) {
	var result NativeAuthorListPage
	if err := p.call(ctx, "authorList", &result, page, query); err != nil {
		return nil, false, 0, err
	}
	return cleanAuthorSummaries(result.Items), result.HasMore, result.Total, nil
}

func (engine *nativeEngine) discoveryProvider(source string) (Provider, error) {
	source = canonicalProviderSource(source)
	p, ok := engine.downloader.provider(source)
	if !ok {
		return nil, errors.New("请选择有效站源")
	}
	return p, nil
}

func (engine *nativeEngine) nativeTags(ctx context.Context, source string) ([]CatalogTag, error) {
	p, err := engine.discoveryProvider(source)
	if err != nil {
		return nil, err
	}
	tags, ok := providerAs[TagProvider](p)
	if !ok {
		return nil, errors.New("该站源不支持标签")
	}
	return tags.Tags(ctx)
}

func (engine *nativeEngine) normalizeNativeItems(items []Drama) []LibraryDrama {
	result := make([]LibraryDrama, 0, len(items))
	seen := map[string]bool{}
	for _, drama := range items {
		if drama.ID == "" || seen[drama.ID] {
			continue
		}
		seen[drama.ID] = true
		result = append(result, NativeNormalize(drama))
	}
	return result
}

func (engine *nativeEngine) nativeTagVideos(ctx context.Context, input nativeInput) (nativeCatalogResult, error) {
	source := canonicalProviderSource(input.Source)
	page := max(1, input.Page)
	tag := strings.TrimSpace(input.Tag)
	if tag == "" {
		tag = strings.TrimSpace(input.Category)
	}
	if tag == "" {
		tag = strings.TrimSpace(input.Query)
	}
	if tag == "" {
		return nativeCatalogResult{}, errors.New("标签无效")
	}
	p, err := engine.discoveryProvider(source)
	if err != nil {
		return nativeCatalogResult{}, err
	}
	provider, ok := providerAs[TagProvider](p)
	if !ok {
		return nativeCatalogResult{}, errors.New("该站源不支持标签")
	}
	items, hasMore, err := provider.TagVideos(ctx, tag, page)
	if err != nil {
		return nativeCatalogResult{}, err
	}
	result := nativeCatalogResult{Page: page, HasMore: hasMore, Items: engine.normalizeNativeItems(items)}
	result.CoverPaths = engine.covers.cachedPaths(result.Items)
	return result, nil
}

func (engine *nativeEngine) nativeHotTags(ctx context.Context, source string) ([]CatalogTag, error) {
	p, err := engine.discoveryProvider(source)
	if err != nil {
		return nil, err
	}
	hot, ok := providerAs[HotTagProvider](p)
	if !ok {
		return []CatalogTag{}, nil
	}
	items, err := hot.HotTags(ctx)
	if err != nil {
		return nil, err
	}
	return cleanCatalogTags(items), nil
}

func (engine *nativeEngine) nativeHotVideos(ctx context.Context, source string) (nativeCatalogResult, error) {
	p, err := engine.discoveryProvider(source)
	if err != nil {
		return nativeCatalogResult{}, err
	}
	hot, ok := providerAs[SearchHotProvider](p)
	if !ok {
		return nativeCatalogResult{}, errors.New("该站源不支持热搜")
	}
	items, err := hot.HotVideos(ctx)
	if err != nil {
		return nativeCatalogResult{}, err
	}
	result := nativeCatalogResult{Page: 1, Items: engine.normalizeNativeItems(items)}
	result.CoverPaths = engine.covers.cachedPaths(result.Items)
	return result, nil
}

func (engine *nativeEngine) nativeAuthorList(ctx context.Context, input nativeInput) (NativeAuthorListPage, error) {
	source := canonicalProviderSource(input.Source)
	page := max(1, input.Page)
	p, err := engine.discoveryProvider(source)
	if err != nil {
		return NativeAuthorListPage{}, err
	}
	provider, ok := providerAs[AuthorDirectoryProvider](p)
	if !ok {
		return NativeAuthorListPage{}, errors.New("该站源不支持作者目录")
	}
	items, hasMore, total, err := provider.AuthorList(ctx, page, strings.TrimSpace(input.Query))
	if err != nil {
		return NativeAuthorListPage{}, err
	}
	return NativeAuthorListPage{Items: cleanAuthorSummaries(items), HasMore: hasMore, Total: total}, nil
}
