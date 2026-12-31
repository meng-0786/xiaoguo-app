package core

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"strings"
	"sync/atomic"
)

// strictSecurityMode 对应设置 → 网络与安全 → 严格安全模式（默认开）。
// Dart 在启动和设置变化时推送；开启后：
//   - 所有外部站源请求只连公网地址（防内网/本机穿透），DNS 解析后直接拨号；
//   - 禁止 HTTPS → HTTP 降级重定向；
//   - 拒绝 URL 里带用户名/密码、以及 localhost/.local/.internal/.home.arpa 主机名；
//   - 每一跳重定向都会重新走上述检查。
//
// 代理服务器本身（用户配置的本地代理）仍经 wrapPublicSafeProxy 放行。
var strictSecurityMode atomic.Bool

func setStrictSecurityMode(enabled bool) { strictSecurityMode.Store(enabled) }

func strictSecurityEnabled() bool { return strictSecurityMode.Load() }

// strictSecurityContext 给外部请求的 context 加上公网访问守卫（已有则不变）。
func strictSecurityContext(ctx context.Context) context.Context {
	if ctx == nil {
		ctx = context.Background()
	}
	if !strictSecurityEnabled() {
		return ctx
	}
	return withPublicNetworkOnly(ctx)
}

// strictSecurityCheckURL 检查外部 URL 的协议、账号信息与本地/内网主机名。
func strictSecurityCheckURL(raw string) error {
	if !strictSecurityEnabled() {
		return nil
	}
	address, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || address.Hostname() == "" ||
		(address.Scheme != "http" && address.Scheme != "https") {
		return errors.New("严格安全模式：只允许 http/https 地址")
	}
	if address.User != nil {
		return errors.New("严格安全模式：链接不能包含用户名或密码")
	}
	host := strings.ToLower(strings.TrimSuffix(address.Hostname(), "."))
	if host == "localhost" || strings.HasSuffix(host, ".localhost") ||
		strings.HasSuffix(host, ".local") || strings.HasSuffix(host, ".internal") ||
		strings.HasSuffix(host, ".home.arpa") {
		return errors.New("严格安全模式：不允许访问本机或内网主机名")
	}
	return nil
}

// strictRedirectCheck 供 http.Client.CheckRedirect 使用：严格模式下每一跳
// 重定向重新检查 URL，并禁止从 HTTPS 降级到 HTTP。
func strictRedirectCheck(next *http.Request, via []*http.Request) error {
	if !strictSecurityEnabled() {
		return nil
	}
	if next == nil || next.URL == nil {
		return errors.New("重定向目标地址无效")
	}
	if err := strictSecurityCheckURL(next.URL.String()); err != nil {
		return err
	}
	if len(via) > 0 {
		previous := via[len(via)-1].URL
		if previous != nil && strings.EqualFold(previous.Scheme, "https") &&
			strings.EqualFold(next.URL.Scheme, "http") {
			return errors.New("严格安全模式禁止 HTTPS 降级到 HTTP")
		}
	}
	return nil
}
