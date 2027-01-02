package main

import (
    "encoding/json"
    "math"
    "os"
    "path/filepath"
    "sync"
    "testing"
    "time"

    "core/profile"
    "github.com/metacubex/mihomo/adapter"
    "github.com/metacubex/mihomo/config"
    "github.com/metacubex/mihomo/constant"
    P "github.com/metacubex/mihomo/constant/provider"
    "github.com/metacubex/mihomo/tunnel"
)

func customHealthProxy(t *testing.T, port int) constant.Proxy {
    t.Helper()
    proxy, err := adapter.ParseProxy(map[string]any{
        "name": "same-name", "type": "socks5", "server": "127.0.0.1", "port": port,
    })
    if err != nil { t.Fatal(err) }
    return proxy
}

func customHealthFixture(t *testing.T) constant.Proxy {
    t.Helper()
    proxy := customHealthProxy(t, 1080)
    oldProxies, oldProviders := tunnel.UpdateProxies(map[string]constant.Proxy{proxy.Name(): proxy}, map[string]P.ProxyProvider{})
    enabled := smartPickEnabled()
    configureSmartPick(false)
    nodeSpeedBps.Lock()
    previousNetwork := nodeSpeedBps.networkKey
    nodeSpeedBps.networkKey = ""
    nodeSpeedBps.Unlock()
    clearNodeSpeedSamples()
    t.Cleanup(func() {
        tunnel.UpdateProxies(oldProxies, oldProviders)
        clearNodeSpeedSamples()
        nodeSpeedBps.Lock()
        nodeSpeedBps.networkKey = previousNetwork
        nodeSpeedBps.Unlock()
        configureSmartPick(enabled)
        profile.InstallAutoSelectRegistry(nil)
    })
    return proxy
}

func reportCustomHealth(t *testing.T, scope string, bps float64) {
    t.Helper()
    data, err := json.Marshal(map[string]any{"name": "same-name", "bps": bps, "scope": scope})
    if err != nil { t.Fatal(err) }
    handleRecordNodeSpeed(string(data))
}

func TestCustomSpeedHealthConfigNetworkAndLateReports(t *testing.T) {
    customHealthFixture(t)
    baseline := delayStats{Score: 80, Median: 100}
    scope := currentNodeSpeedScope()
    if scope == "" { t.Fatal("empty scope") }
    reportCustomHealth(t, scope, 200e6)
    if got := applySpeedHealth(baseline, "same-name"); !got.SpeedMeasured || got.Score != 87 {
        t.Fatalf("current measurement not applied: %+v", got)
    }
    // A same-profile application changes the generation even if node names and
    // adapter identities happen to be unchanged.
    installAppliedCustomizations(nil)
    next := currentNodeSpeedScope()
    if next == scope { t.Fatal("config install did not rotate scope") }
    reportCustomHealth(t, scope, 200e6)
    if got := applySpeedHealth(baseline, "same-name"); got.SpeedMeasured { t.Fatal("late old-config report accepted") }
    reportCustomHealth(t, next, 200e6)
    setNodeSpeedNetworkKey("test-wifi")
    wifi := currentNodeSpeedScope()
    reportCustomHealth(t, next, 200e6)
    if got := applySpeedHealth(baseline, "same-name"); got.SpeedMeasured { t.Fatal("late old-network report accepted") }
    reportCustomHealth(t, wifi, 50e6)
    if got := applySpeedHealth(baseline, "same-name"); !got.SpeedMeasured { t.Fatal("new network report lost") }
    setNodeSpeedNetworkKey("test-wifi")
    if currentNodeSpeedScope() != wifi { t.Fatal("unchanged network invalidated measurements") }
    setNodeSpeedNetworkKey("test-mobile")
    if got := applySpeedHealth(baseline, "same-name"); got.SpeedMeasured { t.Fatal("WiFi sample survived mobile transition") }
}

func TestCustomSpeedHealthProviderIdentityAndExpiry(t *testing.T) {
    proxy := customHealthFixture(t)
    scope := currentNodeSpeedScope()
    baseline := delayStats{Score: 80}
    reportCustomHealth(t, scope, 200e6)
    replacement := customHealthProxy(t, 1080) // same name AND address, new adapter
    tunnel.UpdateProxies(map[string]constant.Proxy{replacement.Name(): replacement}, map[string]P.ProxyProvider{})
    if got := applySpeedHealth(baseline, proxy.Name()); got.SpeedMeasured { t.Fatal("sample used for a replacement adapter") }
    // Before Dart fetches a fresh scope, a report from the old adapter must also
    // be rejected, rather than attached to the new adapter by matching its name.
    clearNodeSpeedSamples()
    reportCustomHealth(t, currentNodeSpeedScope(), 50e6)
    scope = currentNodeSpeedScope()
    newer := customHealthProxy(t, 1081)
    tunnel.UpdateProxies(map[string]constant.Proxy{newer.Name(): newer}, map[string]P.ProxyProvider{})
    reportCustomHealth(t, scope, 200e6)
    fresh := currentNodeSpeedScope()
    if fresh == scope { t.Fatal("provider replacement did not rotate scope") }
    if got := applySpeedHealth(baseline, proxy.Name()); got.SpeedMeasured { t.Fatal("late replaced-node report accepted") }
    reportCustomHealth(t, fresh, 50e6)
    nodeSpeedBps.Lock()
    sample := nodeSpeedBps.samples[proxy.Name()]
    sample.measuredAt = time.Now().Add(-nodeSpeedSampleTTL-time.Second)
    nodeSpeedBps.samples[proxy.Name()] = sample
    nodeSpeedBps.Unlock()
    if got := applySpeedHealth(baseline, proxy.Name()); got.SpeedMeasured { t.Fatal("expired sample still affects health") }
    for _, data := range []string{`{"name":"same-name","bps":100}`, `{"name":"same-name","bps":-1,"scope":"x"}`} { handleRecordNodeSpeed(data) }
    if got := applySpeedHealth(baseline, proxy.Name()); got.SpeedMeasured { t.Fatal("invalid report renewed sample") }
    if score := speedThroughputScore(math.NaN()); score != 0 { t.Fatal("NaN throughput did not fail closed") }
}

func TestCustomSpeedHealthConcurrentScopeChanges(t *testing.T) {
    customHealthFixture(t)
    var wg sync.WaitGroup
    wg.Add(2)
    go func() { defer wg.Done(); for i:=0; i<500; i++ { clearNodeSpeedSamples() } }()
    go func() {
        defer wg.Done()
        for i:=0; i<500; i++ {
            scope := currentNodeSpeedScope()
            reportCustomHealth(t, scope, 50e6)
            _ = applySpeedHealth(delayStats{Score: 80}, "same-name")
        }
    }()
    wg.Wait()
}

func TestCustomConfigPrepareAndReuseDoNotPublishRegistry(t *testing.T) {
    customHealthFixture(t)
    profile.InstallAutoSelectRegistry(nil)
    scope := currentNodeSpeedScope()
    profilePath := filepath.Join(t.TempDir(), "preview.yaml")
    content := `proxies:
  - {name: node, type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - {name: preview, type: select, proxies: [node]}
rules:
  - MATCH,preview
`
    if err := os.WriteFile(profilePath, []byte(content), 0600); err != nil { t.Fatal(err) }
    params := profile.DefaultSetupParams()
    params.ProfilePath = profilePath
    params.Patch = &profile.PatchParams{HealthCheckTimeout: 5000, AutoSelectGroups: true}
    prepared, err := prepareSetup(params)
    if err != nil { t.Fatal(err) }
    if _, ok := profile.AutoSelectCompanionFor("preview"); ok { t.Fatal("preview changed installed registry") }
    if currentNodeSpeedScope() != scope { t.Fatal("preview changed measurement generation") }
    storePreparedSetup(prepared)
    reused, err := prepareSetup(params)
    if err != nil || reused != prepared || !reused.reused { t.Fatalf("prepared config not reused: %v", err) }
    if _, ok := profile.AutoSelectCompanionFor("preview"); ok { t.Fatal("cache reuse published registry before install") }
    installAppliedCustomizations(reused.rawCfg)
    if _, ok := profile.AutoSelectCompanionFor("preview"); !ok { t.Fatal("successful install did not publish registry") }
    if currentNodeSpeedScope() == scope { t.Fatal("successful install kept old measurement scope") }
    installAppliedCustomizations(config.DefaultRawConfig())
    if _, ok := profile.AutoSelectCompanionFor("preview"); ok { t.Fatal("non-custom config retained old registry") }
}
