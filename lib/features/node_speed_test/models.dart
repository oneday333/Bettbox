import 'package:flutter/foundation.dart';

enum NodeSpeedTestStatus { idle, testing, done, error }

const int nodeSpeedTestDurationSeconds = 3;
const String kAirportSpeedTestGroupName = '⚡ 测速';

@immutable
class NodeSpeedTestValue {
  const NodeSpeedTestValue({
    this.status = NodeSpeedTestStatus.idle,
    this.bps = 0,
  });
  final NodeSpeedTestStatus status;
  final double bps;
  bool get isTesting => status == NodeSpeedTestStatus.testing;
}

@immutable
class NodeSpeedTestTarget {
  const NodeSpeedTestTarget(this.cardName, this.proxyName);
  final String cardName;
  final String proxyName;
}

String formatNodeSpeedBps(double bps) {
  final mb = bps / 8e6;
  if (!mb.isFinite || mb <= 0) return '0M/s';
  if (mb >= 1000) return '${(mb / 1000).toStringAsFixed(1)}G/s';
  return '${mb.toStringAsFixed(mb >= 100
      ? 0
      : mb >= 10
      ? 1
      : 2)}M/s';
}

String formatNodeSpeedFull(double bps) =>
    '${(bps / 8e6).toStringAsFixed(2)} MB/s (${(bps / 1e6).toStringAsFixed(1)} Mbps)';
