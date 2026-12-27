package core

import (
	"context"
	"errors"
)

// nativeProbeSource 测速专用的轻请求：向站源模块要求刷新分类，
// 不写入目录缓存，也不拉取整页剧目和封面。分类结果本身不参与测速展示，
// 只以请求是否成功及往返耗时作为连通性判断。
func (engine *nativeEngine) nativeProbeSource(ctx context.Context, source string) error {
	source = canonicalProviderSource(source)
	p, ok := engine.downloader.provider(source)
	if !ok {
		return errors.New("请选择有效站源")
	}
	_, err := p.Categories(ctx, true)
	if errors.Is(err, ErrCategoriesIncomplete) {
		return nil
	}
	return err
}
