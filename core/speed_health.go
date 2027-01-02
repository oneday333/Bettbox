package main

import (
	"encoding/json"
	"math"
	"sync"
)

// Speed weight in the composite health score when a manual speed sample exists.
// Nodes without a manual speed test sample are returned untouched by applySpeedHealth.
const speedHealthWeight = 0.35

var nodeSpeedBps = struct {
	sync.RWMutex
	samples map[string]float64
}{samples: make(map[string]float64)}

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
	bps, ok := nodeSpeedBps.samples[proxyName]
	nodeSpeedBps.RUnlock()
	if !ok {
		return stats
	}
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
	}
	if err := json.Unmarshal([]byte(data), &req); err != nil || req.Name == "" || !(req.Bps >= 0) {
		return
	}
	nodeSpeedBps.Lock()
	nodeSpeedBps.samples[req.Name] = req.Bps
	nodeSpeedBps.Unlock()
	// Only rebuilds ranking for already-enabled smart takeover; never runs speed tests.
	if smartPickEnabled() {
		scheduleSmartPick()
	}
}

func clearNodeSpeedSamples() {
	nodeSpeedBps.Lock()
	nodeSpeedBps.samples = make(map[string]float64)
	nodeSpeedBps.Unlock()
}
