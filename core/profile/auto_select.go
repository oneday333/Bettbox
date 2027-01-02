package profile

import (
	"fmt"
	"strconv"
	"strings"
	"sync"

	"github.com/metacubex/mihomo/config"
)

const (
	autoSelectSuffix = "-自动"
	// Same bundled Qure Auto.svg icon used by native url-test groups.
	autoSelectIcon = "https://cdn.jsdelivr.net/gh/appshubcc/Qure_Style_SVG@main/icon/svg/common/Auto.svg"
)

var autoSelectRegistry = struct {
	sync.RWMutex
	byParent map[string]string
	byCompanion map[string]string
}{byParent: map[string]string{}, byCompanion: map[string]string{}}

// AutoSelectCompanionFor returns the hidden url-test companion group name for a
// policy group in the successfully installed core configuration.
func AutoSelectCompanionFor(parent string) (string, bool) {
	autoSelectRegistry.RLock()
	defer autoSelectRegistry.RUnlock()
	name, ok := autoSelectRegistry.byParent[parent]
	return name, ok
}

// AutoSelectParentFor identifies companions explicitly, independently of their
// display icon or name. Previewing or validating a profile never changes this.
func AutoSelectParentFor(companion string) (string, bool) {
	autoSelectRegistry.RLock()
	defer autoSelectRegistry.RUnlock()
	parent, ok := autoSelectRegistry.byCompanion[companion]
	return parent, ok
}

// InstallAutoSelectRegistry publishes a complete snapshot only after the caller
// has successfully installed raw's parsed core configuration. Build locally and
// replace both maps under one lock: readers never observe a partially built map.
func InstallAutoSelectRegistry(raw *config.RawConfig) {
	byParent := map[string]string{}
	byCompanion := map[string]string{}
	if raw != nil {
		for _, group := range raw.ProxyGroup {
			parent, _ := group["x-auto-parent"].(string)
			name, ok := groupName(group)
			if !ok || parent == "" || group["type"] != "url-test" || group["hidden"] != true {
				continue
			}
			byParent[parent] = name
			byCompanion[name] = parent
		}
	}
	autoSelectRegistry.Lock()
	autoSelectRegistry.byParent = byParent
	autoSelectRegistry.byCompanion = byCompanion
	autoSelectRegistry.Unlock()
}

func autoStringSlice(v any) []string {
	switch list := v.(type) {
	case []any:
		out := make([]string, 0, len(list))
		for _, item := range list {
			if s, ok := item.(string); ok && s != "" {
				out = append(out, s)
			}
		}
		return out
	case []string:
		return append([]string(nil), list...)
	}
	return nil
}

func autoSpecialName(name string) bool {
	switch name {
	case "DIRECT", "REJECT", "REJECT-DROP", "PASS", "PASS-RULE", "COMPATIBLE":
		return true
	}
	return false
}

func autoAllSpecial(proxies []string) bool {
	if len(proxies) == 0 {
		return false
	}
	for _, name := range proxies {
		if !autoSpecialName(name) {
			return false
		}
	}
	return true
}

func autoReachesGroup(from, target string, adj map[string][]string) bool {
	if from == target {
		return true
	}
	seen := map[string]bool{from: true}
	queue := []string{from}
	for len(queue) > 0 {
		cur := queue[0]
		queue = queue[1:]
		for _, next := range adj[cur] {
			if next == target {
				return true
			}
			if !seen[next] {
				seen[next] = true
				queue = append(queue, next)
			}
		}
	}
	return false
}

// patchAutoSelectGroups injects a hidden url-test companion group per select group
// that can hold proxy candidates, and puts the companion first in the parent's
// member list so users can opt into automatic selection (or keep manual picks).
func patchAutoSelectGroups(raw *config.RawConfig, params *PatchParams) {
	if len(raw.ProxyGroup) == 0 {
		return
	}

	groupMap := make(map[string]map[string]any, len(raw.ProxyGroup))
	usedNames := make(map[string]bool, len(raw.ProxyGroup)+len(raw.Proxy))
	adj := make(map[string][]string, len(raw.ProxyGroup))
	for _, group := range raw.ProxyGroup {
		name, ok := groupName(group)
		if !ok {
			continue
		}
		groupMap[name] = group
		usedNames[name] = true
	}
	for name, group := range groupMap {
		for _, member := range autoStringSlice(group["proxies"]) {
			if _, isGroup := groupMap[member]; isGroup {
				adj[name] = append(adj[name], member)
			}
		}
	}
	for _, proxy := range raw.Proxy {
		if proxy != nil {
			if name, ok := proxy["name"].(string); ok && name != "" {
				usedNames[name] = true
			}
		}
	}

	interval := 600
	if params.TestInterval != nil {
		interval = *params.TestInterval
	}
	tolerance := 50
	if params.TestTolerance != nil {
		tolerance = *params.TestTolerance
	}

	nextGroups := make([]map[string]any, 0, len(raw.ProxyGroup)*2)
	for _, parent := range raw.ProxyGroup {
		if parent == nil {
			continue
		}
		parentName, ok := groupName(parent)
		if !ok || strings.ToLower(fmt.Sprint(parent["type"])) != "select" {
			nextGroups = append(nextGroups, parent)
			continue
		}

		var candidates []string
		seen := map[string]bool{}
		for _, member := range autoStringSlice(parent["proxies"]) {
			if member == "" || member == parentName || seen[member] || autoSpecialName(member) {
				continue
			}
			if child, isGroup := groupMap[member]; isGroup {
				// Never reference a child group that can reach this parent (cycle guard),
				// and skip pure REJECT/DIRECT wrapper groups.
				if autoReachesGroup(member, parentName, adj) || autoAllSpecial(autoStringSlice(child["proxies"])) {
					continue
				}
			}
			seen[member] = true
			candidates = append(candidates, member)
		}

		hasSource := hasGroupSource(parent)
		if len(candidates) == 0 && !hasSource {
			nextGroups = append(nextGroups, parent)
			continue
		}

		base := parentName + autoSelectSuffix
		companionName := base
		for suffix := 2; usedNames[companionName]; suffix++ {
			companionName = base + "-" + strconv.Itoa(suffix)
		}
		usedNames[companionName] = true
		companion := map[string]any{
			"name":           companionName,
			"type":           "url-test",
			"url":            "https://www.gstatic.com/generate_204",
			"interval":       interval,
			"tolerance":      tolerance,
			"lazy":           true,
			"hidden":         true,
			"icon":           autoSelectIcon,
			"exclude-type":   "DIRECT",
			"empty-fallback": "REJECT",
			"x-auto-parent":  parentName,
		}
		if len(candidates) > 0 {
			proxiesAny := make([]any, len(candidates))
			for i, c := range candidates {
				proxiesAny[i] = c
			}
			companion["proxies"] = proxiesAny
		}
		if hasSource {
			for _, key := range []string{
				"use", "include-all", "include-all-proxies", "include-all-providers",
				"filter", "exclude-filter", "exclude-type",
			} {
				if value, exists := parent[key]; exists {
					companion[key] = value
				}
			}
		}
		if params.HealthCheckTimeout != defaultHealthCheckTimeout && params.HealthCheckTimeout > 0 {
			companion["timeout"] = params.HealthCheckTimeout
		}

		nextGroups = append(nextGroups, companion)
		existing := autoStringSlice(parent["proxies"])
		merged := make([]any, 0, len(existing)+1)
		merged = append(merged, companionName)
		for _, item := range existing {
			if item != companionName {
				merged = append(merged, item)
			}
		}
		parent["proxies"] = merged
		nextGroups = append(nextGroups, parent)
	}

	raw.ProxyGroup = nextGroups
}
