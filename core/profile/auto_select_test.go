package profile

import (
	"sync"
	"testing"
)

func findGroupByName(groups []map[string]any, name string) map[string]any {
	for _, group := range groups {
		if n, ok := groupName(group); ok && n == name {
			return group
		}
	}
	return nil
}

func stringSetOf(items []any) map[string]bool {
	out := map[string]bool{}
	for _, item := range items {
		if s, ok := item.(string); ok {
			out[s] = true
		}
	}
	return out
}

func TestPatchAutoSelectGroupsOptIn(t *testing.T) {
	InstallAutoSelectRegistry(nil)
	t.Cleanup(func() { InstallAutoSelectRegistry(nil) })
	const yamlDoc = `
proxy-groups:
  - name: GLOBAL
    type: select
    proxies: [HK1, DIRECT]
  - name: 香港-自动选择
    type: url-test
    url: https://example.com/204
    proxies: [HK1, HK2]
  - name: 香港
    type: select
    proxies: [香港-自动选择, HK1, HK2, DIRECT]
  - name: 直连组
    type: select
    proxies: [DIRECT, REJECT]
  - name: 纯节点组
    type: select
    proxies: [HK1, JP1, JP1]
`
	raw := parsePatchProfile(t, yamlDoc)
	if _, err := ApplyPatch(raw, patchParams(t, `{}`)); err != nil {
		t.Fatal(err)
	}
	if _, ok := AutoSelectCompanionFor("香港"); ok {
		t.Fatalf("auto select should not be injected when auto-select-groups is disabled")
	}
	manual := findGroupByName(raw.ProxyGroup, "纯节点组")
	if manual == nil || len(autoStringSlice(manual["proxies"])) != 2 {
		t.Fatalf("proxies mutated without opt-in: %v", manual)
	}

	raw2 := parsePatchProfile(t, yamlDoc)
	if _, err := ApplyPatch(raw2, patchParams(t, `{"auto-select-groups":true}`)); err != nil {
		t.Fatal(err)
	}
	if _, ok := AutoSelectCompanionFor("香港"); ok {
		t.Fatal("preparing a patched profile changed the installed registry")
	}
	InstallAutoSelectRegistry(raw2)

	hkAuto, ok := AutoSelectCompanionFor("香港")
	if !ok || hkAuto == "香港-自动选择" || hkAuto == "" {
		t.Fatalf("unexpected companion name for 香港: %q ok=%v", hkAuto, ok)
	}
	hkComp := findGroupByName(raw2.ProxyGroup, hkAuto)
	if hkComp == nil || hkComp["type"] != "url-test" || hkComp["hidden"] != true || hkComp["icon"] != autoSelectIcon {
		t.Fatalf("companion group invalid: %v", hkComp)
	}
	hkParent := findGroupByName(raw2.ProxyGroup, "香港")
	merged := autoStringSlice(hkParent["proxies"])
	if len(merged) == 0 || merged[0] != hkAuto {
		t.Fatalf("parent proxies should lead with companion: %v", merged)
	}
	compMembers := stringSetOf(hkComp["proxies"].([]any))
	if compMembers["DIRECT"] || !compMembers["HK1"] {
		t.Fatalf("companion candidates wrong: %v", compMembers)
	}

	// Groups made only of DIRECT/REJECT get no companion.
	if _, ok := AutoSelectCompanionFor("直连组"); ok {
		t.Fatalf("DIRECT-only group should not receive auto select")
	}

	// Duplicate members in parent are deduplicated in companion candidates.
	pureAuto, ok := AutoSelectCompanionFor("纯节点组")
	if !ok {
		t.Fatalf("纯节点组 should receive auto select")
	}
	pureComp := findGroupByName(raw2.ProxyGroup, pureAuto)
	if got := autoStringSlice(pureComp["proxies"]); len(got) != 2 || got[0] != "HK1" || got[1] != "JP1" {
		t.Fatalf("dedup failed: %v", got)
	}

	// Companion candidates must not reference the companion itself or form a self loop.
	if autoReachesGroup(hkAuto, "香港", map[string][]string{
		hkAuto: autoStringSlice(hkComp["proxies"]),
	}) {
		t.Fatalf("companion forms a self loop")
	}
}

func TestAutoSelectPreviewDoesNotReplaceInstalledRegistry(t *testing.T) {
	defer InstallAutoSelectRegistry(nil)
	installed := parsePatchProfile(t, `proxy-groups:
  - {name: active, type: select, proxies: [node-a]}
`)
	params := patchParams(t, `{"auto-select-groups":true}`)
	patchAutoSelectGroups(installed, params)
	InstallAutoSelectRegistry(installed)
	active, ok := AutoSelectCompanionFor("active")
	if !ok { t.Fatal("active companion missing") }
	preview := parsePatchProfile(t, `proxy-groups:
  - {name: preview, type: select, proxies: [node-b]}
`)
	patchAutoSelectGroups(preview, params)
	if got, ok := AutoSelectCompanionFor("active"); !ok || got != active {
		t.Fatal("preview replaced the active registry")
	}
	if _, ok := AutoSelectCompanionFor("preview"); ok { t.Fatal("preview leaked into active registry") }
	if parent, ok := AutoSelectParentFor(active); !ok || parent != "active" {
		t.Fatal("explicit companion identity missing")
	}
	InstallAutoSelectRegistry(preview)
	if _, ok := AutoSelectCompanionFor("active"); ok { t.Fatal("old registry survived install") }
	InstallAutoSelectRegistry(nil)
	if _, ok := AutoSelectCompanionFor("preview"); ok { t.Fatal("disabled registry was not cleared") }
}

func TestAutoSelectRegistryConcurrentInstallAndPreview(t *testing.T) {
	defer InstallAutoSelectRegistry(nil)
	raw := parsePatchProfile(t, `proxy-groups:
  - {name: active, type: select, proxies: [node-a]}
`)
	params := patchParams(t, `{"auto-select-groups":true}`)
	patchAutoSelectGroups(raw, params)
	InstallAutoSelectRegistry(raw)
	var wg sync.WaitGroup
	wg.Add(3)
	go func() {
		defer wg.Done()
		for i := 0; i < 500; i++ { InstallAutoSelectRegistry(raw) }
	}()
	go func() {
		defer wg.Done()
		for i := 0; i < 500; i++ {
			if _, ok := AutoSelectCompanionFor("active"); !ok { t.Error("partial registry observed"); return }
			if _, ok := AutoSelectParentFor("active-自动"); !ok { t.Error("partial reverse registry observed"); return }
		}
	}()
	go func() {
		defer wg.Done()
		for i := 0; i < 500; i++ {
			preview := parsePatchProfile(t, `proxy-groups:
  - {name: preview, type: select, proxies: [node-b]}
`)
			patchAutoSelectGroups(preview, params)
		}
	}()
	wg.Wait()
}
