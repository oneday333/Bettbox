package main

import (
	"encoding/json"
	"math"
	"maps"
	"strconv"
	"sync"
	"time"

	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

// Speed weight in the composite health score when a manual speed sample exists.
// Nodes without a manual speed test sample are returned untouched by applySpeedHealth.
const speedHealthWeight = 0.35
const nodeSpeedSampleTTL = 30 * time.Minute

type nodeSpeedSample struct {
	bps float64
	measuredAt time.Time
	proxy constant.Proxy
	fingerprint uint64
}

// The scope is opaque to Dart. Rotating it invalidates both stored measurements
// and reports still in flight from an earlier configuration or network.
var nodeSpeedSession = strconv.FormatInt(time.Now().UnixNano(), 36)

var nodeSpeedBps = struct {
	sync.RWMutex
	samples map[string]nodeSpeedSample
	generation uint64
	networkKey string
	proxies map[string]constant.Proxy
}{samples: make(map[string]nodeSpeedSample), generation: 1}

func currentNodeSpeedScopeLocked() string {
	return nodeSpeedSession + "-" + strconv.FormatUint(nodeSpeedBps.generation, 36)
}

func currentNodeSpeedScope() string {
	proxies := nodeSpeedProxySnapshot()
	nodeSpeedBps.Lock()
	defer nodeSpeedBps.Unlock()
	if !maps.Equal(nodeSpeedBps.proxies, proxies) {
		resetNodeSpeedSamplesLocked()
		nodeSpeedBps.proxies = proxies
	}
	return currentNodeSpeedScopeLocked()
}

func nodeSpeedProxySnapshot() map[string]constant.Proxy {
	proxies := maps.Clone(tunnel.Proxies())
	if proxies == nil {
		proxies = make(map[string]constant.Proxy)
	}
	for _, provider := range tunnel.Providers() {
		for _, proxy := range provider.Proxies() {
			if _, exists := proxies[proxy.Name()]; !exists {
				proxies[proxy.Name()] = proxy
			}
		}
	}
	return proxies
}

func resetNodeSpeedSamplesLocked() {
	nodeSpeedBps.generation++
	nodeSpeedBps.samples = make(map[string]nodeSpeedSample)
}

func setNodeSpeedNetworkKey(key string) {
	if key == "" {
		return
	}
	nodeSpeedBps.Lock()
	defer nodeSpeedBps.Unlock()
	if key != nodeSpeedBps.networkKey {
		nodeSpeedBps.networkKey = key
		resetNodeSpeedSamplesLocked()
	}
}

// speedThroughputScore maps measured download throughput (bits/s) to 0..100 on a
// logarithmic scale anchored to common broadband tiers (Mbps -> score):
// 2 -> 20, 10 -> 50, 50 -> 75, 200 -> 100 (clamped above 200, linear log down to 1).
func speedThroughputScore(bps float64) float64 {
	mbps := bps / 1e6
	if !(mbps > 0) {
		return 0
	}
	l := math.Log2(mbps)
	l2 := math.Log2(2)
	l10 := math.Log2(10)
	l50 := math.Log2(50)
	l200 := math.Log2(200)
	switch {
	case mbps >= 200:
		return 100
	case mbps >= 50:
		return 75 + 25*(l-l50)/(l200-l50)
	case mbps >= 10:
		return 50 + 25*(l-l10)/(l50-l10)
	case mbps >= 2:
		return 20 + 30*(l-l2)/(l10-l2)
	default:
		return math.Max(0, 20*(l/l2))
	}
}

func applySpeedHealth(stats delayStats, proxyName string) delayStats {
	if proxyName == "" {
		return stats
	}
	nodeSpeedBps.RLock()
	sample, ok := nodeSpeedBps.samples[proxyName]
	generation := nodeSpeedBps.generation
	nodeSpeedBps.RUnlock()
	if !ok || time.Since(sample.measuredAt) >= nodeSpeedSampleTTL {
		return stats
	}
	// Providers may replace a node without a full configuration reload, even
	// keeping its name and address. Require the exact measured adapter instance.
	proxy := resolveDelayProxies(map[string]struct{}{proxyName: {}})[proxyName]
	if proxy != sample.proxy || delayFingerprint(proxy) != sample.fingerprint {
		return stats
	}
	nodeSpeedBps.RLock()
	current := generation == nodeSpeedBps.generation
	nodeSpeedBps.RUnlock()
	if !current {
		return stats
	}
	bps := sample.bps
	stats.SpeedMeasured = true
	stats.SpeedBps = bps
	if stats.Score < 0 {
		return stats
	}
	composite := (1-speedHealthWeight)*float64(stats.Score) + speedHealthWeight*speedThroughputScore(bps)
	stats.Score = int(math.Max(0, math.Min(100, math.Round(composite))))
	return stats
}

func handleRecordNodeSpeed(data string) {
	var req struct {
		Name string  `json:"name"`
		Bps  float64 `json:"bps"`
		Scope string `json:"scope"`
	}
	if err := json.Unmarshal([]byte(data), &req); err != nil || req.Name == "" || req.Scope == "" || !(req.Bps >= 0) || math.IsInf(req.Bps, 0) {
		return
	}
	proxy := resolveDelayProxies(map[string]struct{}{req.Name: {}})[req.Name]
	fingerprint := delayFingerprint(proxy)
	if fingerprint == 0 {
		return
	}
	nodeSpeedBps.Lock()
	if req.Scope != currentNodeSpeedScopeLocked() || nodeSpeedBps.proxies[req.Name] != proxy {
		nodeSpeedBps.Unlock()
		return
	}
	nodeSpeedBps.samples[req.Name] = nodeSpeedSample{bps: req.Bps, measuredAt: time.Now(), proxy: proxy, fingerprint: fingerprint}
	nodeSpeedBps.Unlock()
	// Only rebuilds ranking for already-enabled smart takeover; never runs speed tests.
	if smartPickEnabled() {
		scheduleSmartPick()
	}
}

func clearNodeSpeedSamples() {
	nodeSpeedBps.Lock()
	resetNodeSpeedSamplesLocked()
	nodeSpeedBps.Unlock()
}
