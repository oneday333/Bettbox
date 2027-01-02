package main

import (
	"encoding/json"
	"sync"
	"time"

	"core/profile"
	"github.com/metacubex/mihomo/adapter/outboundgroup"
	"github.com/metacubex/mihomo/tunnel"
)

type syncAutoSelectRequest struct {
	Set   map[string][]string `json:"set"`
	Reset []string            `json:"reset"`
}

var autoSelectRefresh struct {
	mu     sync.Mutex
	timer  *time.Timer
	groups map[*outboundgroup.URLTest]struct{}
}

func handleSyncAutoSelectTargets(data string) {
	var req syncAutoSelectRequest
	if err := json.Unmarshal([]byte(data), &req); err != nil {
		return
	}
	proxies := tunnel.Proxies()
	changed := make([]*outboundgroup.URLTest, 0, len(req.Set)+len(req.Reset))
	apply := func(parent string, names []string) {
		companionName, ok := profile.AutoSelectCompanionFor(parent)
		if !ok {
			return
		}
		p := proxies[companionName]
		if p == nil {
			return
		}
		_, group, ok := proxyGroupOf(p)
		if !ok {
			return
		}
		ut, ok := group.(*outboundgroup.URLTest)
		if !ok {
			return
		}
		if ut.SetAllowedProxyNames(names) {
			changed = append(changed, ut)
		}
	}
	for parent, names := range req.Set {
		if names == nil {
			names = []string{}
		}
		apply(parent, names)
	}
	for _, parent := range req.Reset {
		apply(parent, nil)
	}

	if len(changed) == 0 {
		return
	}
	autoSelectRefresh.mu.Lock()
	if autoSelectRefresh.groups == nil {
		autoSelectRefresh.groups = map[*outboundgroup.URLTest]struct{}{}
	}
	for _, ut := range changed {
		autoSelectRefresh.groups[ut] = struct{}{}
	}
	if autoSelectRefresh.timer != nil {
		autoSelectRefresh.timer.Stop()
	}
	autoSelectRefresh.timer = time.AfterFunc(800*time.Millisecond, func() {
		autoSelectRefresh.mu.Lock()
		pending := autoSelectRefresh.groups
		autoSelectRefresh.groups = nil
		autoSelectRefresh.timer = nil
		autoSelectRefresh.mu.Unlock()
		if isCoreSuspended() || !isProxyRunning() {
			return
		}
		for ut := range pending {
			ut.RunHealthCheckAsync()
		}
		if smartPickEnabled() {
			scheduleSmartPick()
		}
	})
	autoSelectRefresh.mu.Unlock()
}
