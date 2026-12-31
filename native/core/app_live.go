package core

import (
	"context"
	"errors"
	"strings"
)

// LiveRoom 是模块返回的直播间入口信息。
//
// 两种打开方式：
//  1. URL 非空：App 直接用 WebView 打开模块给的直播页；
//  2. 否则用 App 内置的直播宿主页加载糖心 LiveSDK，需要
//     roomId / appId / hostUid，登录断言由 liveAssertion 按需获取。
type LiveRoom struct {
	Live       bool   `json:"live,omitempty"`
	Title      string `json:"title,omitempty"`
	RoomID     string `json:"roomId,omitempty"`
	AppID      string `json:"appId,omitempty"`
	HostUID    string `json:"hostUid,omitempty"`
	Debuggable bool   `json:"debuggable,omitempty"`
	URL        string `json:"url,omitempty"`
	Reason     string `json:"reason,omitempty"`
}

type LiveAssertion struct {
	AppID     string `json:"appId"`
	Assertion string `json:"assertion"`
	ExpiresIn int    `json:"expiresIn"`
}

// LiveProvider 由模块按需实现（没有新增 manifest capability，旧版模块清单无需变化）。
// 模块导出 liveRoom(drama) 与 liveAssertion(runtimeOrigin) 即可使用直播入口。
type LiveProvider interface {
	LiveRoom(ctx context.Context, drama LibraryDrama) (LiveRoom, error)
	LiveAssertion(ctx context.Context, runtimeOrigin string) (LiveAssertion, error)
}

func (p *jsProvider) LiveRoom(ctx context.Context, drama LibraryDrama) (LiveRoom, error) {
	var result LiveRoom
	if err := p.call(ctx, "liveRoom", &result, drama); err != nil {
		return LiveRoom{}, err
	}
	result.RoomID = strings.TrimSpace(result.RoomID)
	result.AppID = strings.TrimSpace(result.AppID)
	result.HostUID = strings.TrimSpace(result.HostUID)
	result.URL = strings.TrimSpace(result.URL)
	result.Title = strings.TrimSpace(result.Title)
	result.Reason = strings.TrimSpace(result.Reason)
	return result, nil
}

func (p *jsProvider) LiveAssertion(ctx context.Context, runtimeOrigin string) (LiveAssertion, error) {
	var result LiveAssertion
	if err := p.call(ctx, "liveAssertion", &result, runtimeOrigin); err != nil {
		return LiveAssertion{}, err
	}
	result.AppID = strings.TrimSpace(result.AppID)
	result.Assertion = strings.TrimSpace(result.Assertion)
	if result.AppID == "" || result.Assertion == "" || result.ExpiresIn <= 0 {
		return LiveAssertion{}, errors.New("糖心未返回有效的直播登录凭证")
	}
	return result, nil
}

func (engine *nativeEngine) sourceLiveRoom(ctx context.Context, source string, drama LibraryDrama) (LiveRoom, error) {
	p, ok := engine.downloader.provider(source)
	if !ok {
		return LiveRoom{}, errNativeBuildSource
	}
	live, ok := p.(LiveProvider)
	if !ok {
		return LiveRoom{Reason: "当前站源不支持直播"}, nil
	}
	room, err := live.LiveRoom(ctx, drama)
	if err != nil {
		return LiveRoom{}, err
	}
	if room.Live && room.RoomID == "" && room.URL == "" {
		return LiveRoom{Reason: "直播间信息不完整"}, nil
	}
	return room, nil
}

func (engine *nativeEngine) sourceLiveAssertion(ctx context.Context, source, runtimeOrigin string) (LiveAssertion, error) {
	if strings.TrimSpace(runtimeOrigin) == "" {
		return LiveAssertion{}, errors.New("直播来源无效")
	}
	p, ok := engine.downloader.provider(source)
	if !ok {
		return LiveAssertion{}, errNativeBuildSource
	}
	live, ok := p.(LiveProvider)
	if !ok {
		return LiveAssertion{}, errors.New("当前站源不支持直播")
	}
	return live.LiveAssertion(ctx, runtimeOrigin)
}
