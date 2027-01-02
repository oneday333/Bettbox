package outboundgroup

import (
	"math"
	"time"

	C "github.com/metacubex/mihomo/constant"
)

const unmeasuredPickHold = time.Second

func (u *URLTest) forgetUnmeasuredPick() {
	u.fastSingle.ForgetAfter(unmeasuredPickHold, func(pick C.Proxy) bool {
		return pick.LastDelayForTestUrl(u.testUrl) == math.MaxUint16
	})
}

func (u *URLTest) keepDeadFastNode(proxies []C.Proxy, fastNode C.Proxy, fast C.Proxy) C.Proxy {
	if fastNode == nil || fast.AliveForTestUrl(u.testUrl) {
		return nil
	}
	name := fastNode.Name()
	for _, proxy := range proxies {
		if proxy.Name() == name {
			return proxy
		}
	}
	return nil
}

var SmartPick func(group, url string, proxies []C.Proxy, current C.Proxy) C.Proxy

func (u *URLTest) smartPick(proxies []C.Proxy, fastNode C.Proxy) C.Proxy {
	if SmartPick == nil {
		return nil
	}
	return SmartPick(u.Name(), u.testUrl, proxies, fastNode)
}

func (u *URLTest) ResetPick() {
	u.fastSingle.Reset()
}

// SetAllowedProxyNames restricts a GroupBase to the given member names at runtime.
// A nil slice clears the restriction; a non-nil slice (even empty) filters members.
func (gb *GroupBase) SetAllowedProxyNames(names []string) bool {
	gb.getProxiesMutex.Lock()
	defer gb.getProxiesMutex.Unlock()
	var next map[string]struct{}
	if names != nil {
		next = make(map[string]struct{}, len(names))
		for _, name := range names {
			if name != "" {
				next[name] = struct{}{}
			}
		}
	}
	if equalAllowedNames(gb.allowedNames, next) {
		return false
	}
	gb.allowedNames = next
	gb.providerVersions = nil
	gb.providerProxies = nil
	return true
}

func equalAllowedNames(a, b map[string]struct{}) bool {
	if len(a) != len(b) {
		return false
	}
	// Distinguish nil (unrestricted) from non-nil empty (no allowed members).
	if (a == nil) != (b == nil) {
		return false
	}
	for k := range a {
		if _, ok := b[k]; !ok {
			return false
		}
	}
	return true
}

// SetAllowedProxyNames updates the candidates of a URLTest group without reloading
// the core configuration and clears any pinned selection so it re-picks within them.
func (u *URLTest) SetAllowedProxyNames(names []string) bool {
	if !u.GroupBase.SetAllowedProxyNames(names) {
		return false
	}
	u.selected.Store("")
	u.fastSingle.Reset()
	return true
}

// RunHealthCheckAsync re-measures delays of the current pool in the background.
func (u *URLTest) RunHealthCheckAsync() {
	go u.healthCheck()
}
