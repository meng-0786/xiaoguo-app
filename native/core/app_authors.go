package core

import (
	"context"
	"errors"
	"strconv"
	"strings"
	"time"
)

const nativeAuthorCacheTTL = 5 * time.Minute

type nativeAuthorProfileCache struct {
	profile AuthorProfile
	at      time.Time
}

type nativeAuthorPageCache struct {
	items   []LibraryDrama
	hasMore bool
	page    int
	at      time.Time
}

func nativeAuthorID(raw string) string {
	id := strings.TrimSpace(raw)
	if id == "" || len(id) > 256 || strings.ContainsAny(id, "\x00\r\n") {
		return ""
	}
	return id
}

func nativeAuthorKey(source, authorID string) string {
	return canonicalProviderSource(source) + "|" + authorID
}

func (engine *nativeEngine) nativeAuthorProvider(source string) (AuthorProvider, error) {
	p, ok := engine.downloader.provider(canonicalProviderSource(source))
	if !ok {
		return nil, errors.New("请选择有效站源")
	}
	author, ok := providerAs[AuthorProvider](p)
	if !ok {
		return nil, errors.New("该站源暂不支持作者主页")
	}
	return author, nil
}

func (engine *nativeEngine) nativeAuthorInfo(ctx context.Context, input nativeInput) (AuthorProfile, error) {
	source := canonicalProviderSource(input.Source)
	authorID := nativeAuthorID(input.AuthorID)
	if authorID == "" {
		return AuthorProfile{}, errors.New("作者 ID 无效")
	}
	key := nativeAuthorKey(source, authorID)
	now := time.Now()
	engine.mu.Lock()
	if cached, ok := engine.authorProfiles[key]; ok && !input.Force && now.Sub(cached.at) < nativeAuthorCacheTTL {
		engine.mu.Unlock()
		return cached.profile, nil
	}
	engine.mu.Unlock()
	provider, err := engine.nativeAuthorProvider(source)
	if err != nil {
		return AuthorProfile{}, err
	}
	profile, err := retryOnTokenError(ctx, func() (AuthorProfile, error) {
		return provider.AuthorInfo(ctx, authorID)
	})
	if err != nil {
		return AuthorProfile{}, err
	}
	if profile.ID == "" {
		profile.ID = authorID
	}
	if profile.ID != authorID {
		return AuthorProfile{}, errors.New("作者资料与请求不一致")
	}
	clean := cloneAuthorProfile(&profile)
	if clean == nil {
		return AuthorProfile{}, errors.New("站源未返回作者资料")
	}
	engine.mu.Lock()
	if engine.authorProfiles == nil {
		engine.authorProfiles = map[string]nativeAuthorProfileCache{}
	}
	engine.authorProfiles[key] = nativeAuthorProfileCache{profile: *clean, at: time.Now()}
	engine.mu.Unlock()
	return *clean, nil
}

func (engine *nativeEngine) nativeAuthorPage(ctx context.Context, input nativeInput) (nativeCatalogResult, error) {
	source := canonicalProviderSource(input.Source)
	authorID := nativeAuthorID(input.AuthorID)
	if authorID == "" {
		return nativeCatalogResult{}, errors.New("作者 ID 无效")
	}
	page := max(1, input.Page)
	key := nativeAuthorKey(source, authorID)
	pageKey := key + "|" + strconv.Itoa(page)
	now := time.Now()
	engine.mu.Lock()
	if cached, ok := engine.authorPages[pageKey]; ok && !input.Force && now.Sub(cached.at) < nativeAuthorCacheTTL {
		result := nativeCatalogResult{Items: append([]LibraryDrama{}, cached.items...), Page: cached.page, HasMore: cached.hasMore, Fresh: true}
		engine.mu.Unlock()
		result.CoverPaths = engine.covers.cachedPaths(result.Items)
		return result, nil
	}
	engine.mu.Unlock()
	provider, err := engine.nativeAuthorProvider(source)
	if err != nil {
		return nativeCatalogResult{}, err
	}
	type authorPageResult struct {
		items []Drama
		more  bool
	}
	fresh, err := retryOnTokenError(ctx, func() (authorPageResult, error) {
		items, more, err := provider.AuthorPage(ctx, authorID, page)
		return authorPageResult{items: items, more: more}, err
	})
	if err != nil {
		return nativeCatalogResult{}, err
	}
	result := nativeCatalogResult{Page: page, HasMore: fresh.more}
	seen := map[string]bool{}
	for _, drama := range fresh.items {
		if drama.ID == "" || seen[drama.ID] {
			continue
		}
		seen[drama.ID] = true
		result.Items = append(result.Items, NativeNormalize(drama))
	}
	engine.mu.Lock()
	if engine.authorPages == nil {
		engine.authorPages = map[string]nativeAuthorPageCache{}
	}
	for cachedKey, entry := range engine.authorPages {
		if now.Sub(entry.at) >= nativeAuthorCacheTTL {
			delete(engine.authorPages, cachedKey)
		}
	}
	engine.authorPages[pageKey] = nativeAuthorPageCache{items: append([]LibraryDrama{}, result.Items...), hasMore: result.HasMore, page: page, at: time.Now()}
	engine.mu.Unlock()
	result.CoverPaths = engine.covers.cachedPaths(result.Items)
	return result, nil
}
