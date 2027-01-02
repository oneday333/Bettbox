package main

import (
    "encoding/json"
    "testing"

    "core/profile"
    "github.com/metacubex/mihomo/config"
    "github.com/metacubex/mihomo/tunnel"
)

func TestCustomAutoSelectIdentityAndScopedFilter(t *testing.T) {
    customHealthFixture(t)
    raw, err := config.UnmarshalRawConfig([]byte(`proxies:
  - {name: node-a, type: socks5, server: 127.0.0.1, port: 1080}
  - {name: node-b, type: socks5, server: 127.0.0.1, port: 1081}
proxy-groups:
  - {name: policy, type: select, proxies: [node-a, node-b]}
  - name: user-hidden
    type: url-test
    hidden: true
    icon: https://cdn.jsdelivr.net/gh/appshubcc/Qure_Style_SVG@main/icon/svg/common/Auto.svg
    proxies: [node-a, node-b]
    url: https://example.com/204
    lazy: true
    interval: 600
rules:
  - MATCH,policy
`))
    if err != nil { t.Fatal(err) }
    if _, err := profile.ApplyPatch(raw, &profile.PatchParams{HealthCheckTimeout: 5000, AutoSelectGroups: true}); err != nil { t.Fatal(err) }
    cfg, err := config.ParseRawConfig(raw)
    if err != nil { t.Fatal(err) }
    tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
    installAppliedCustomizations(raw)
    t.Cleanup(func() {
        autoSelectRefresh.mu.Lock()
        if autoSelectRefresh.timer != nil { autoSelectRefresh.timer.Stop() }
        autoSelectRefresh.timer = nil
        autoSelectRefresh.groups = nil
        autoSelectRefresh.mu.Unlock()
    })
    scope := currentNodeSpeedScope()
    companion, ok := profile.AutoSelectCompanionFor("policy")
    if !ok { t.Fatal("companion not installed") }
    data, err := marshalProxies(cfg.Proxies)
    if err != nil { t.Fatal(err) }
    var payload proxiesPayload
    if err := json.Unmarshal(data, &payload); err != nil { t.Fatal(err) }
    if payload.SpeedSampleScope != scope { t.Fatal("payload scope does not identify installed config") }
    found := false
    for _, group := range payload.Groups {
        if group.Name == companion {
            found = true
            if group.AutoSelectParent == nil || *group.AutoSelectParent != "policy" { t.Fatal("explicit companion identity missing") }
        } else if group.AutoSelectParent != nil {
            t.Fatalf("ordinary group identified as companion: %s", group.Name)
        }
    }
    if !found { t.Fatal("companion absent from raw group payload") }
    request := func(scope string) string {
        data, err := json.Marshal(map[string]any{"scope": scope, "set": map[string][]string{"policy": {"node-b"}}})
        if err != nil { t.Fatal(err) }
        return string(data)
    }
    _, group, ok := proxyGroupOf(cfg.Proxies[companion])
    if !ok { t.Fatal("companion is not a group") }
    if handleSyncAutoSelectTargets(request("stale")) { t.Fatal("stale update acknowledged") }
    if len(group.Proxies()) != 2 { t.Fatal("stale update modified candidate pool") }
    if !handleSyncAutoSelectTargets(request(scope)) { t.Fatal("current update rejected") }
    members := group.Proxies()
    if len(members) != 1 || members[0].Name() != "node-b" { t.Fatal("candidate filter not applied") }
    clearNodeSpeedSamples()
    if handleSyncAutoSelectTargets(request(scope)) { t.Fatal("late update survived generation change") }
}
