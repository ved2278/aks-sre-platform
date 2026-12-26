// Step load test for podinfo: one constant-arrival-rate stage per target rate, run back to back.
// Each stage is judged against the SLOs in gitops/manifests/slo/podinfo-slo-rules.yaml, as the client sees them:
//   latency:      99% of requests finish in under 250 ms
//   availability: under 0.5% of requests fail
// plus no dropped requests (k6 could send everything it was asked to).
import http from 'k6/http';
import { Rate } from 'k6/metrics';

const RATES = (__ENV.STAGES || '50,100,200,400,800').split(',').map(Number);
const SECONDS = Number(__ENV.STAGE_SECONDS || 120);
const TARGET = __ENV.TARGET || 'http://podinfo.demo.svc.cluster.local:9898/';
const within = new Rate('within_250ms');

const scenarios = {};
const thresholds = {};
// Scenario names carry the stage number, so the same rate can be used twice (scripts/chaos.sh runs 50,50,50).
const stageName = (rate, i) => `s${i + 1}_rps_${rate}`;
RATES.forEach((rate, i) => {
  const name = stageName(rate, i);
  scenarios[name] = {
    executor: 'constant-arrival-rate',
    rate, timeUnit: '1s', duration: `${SECONDS}s`,
    startTime: `${i * SECONDS}s`,
    // capped so an overloaded podinfo cannot make k6 itself run out of memory; if 400 VUs are not
    // enough, the extra requests show up as dropped_iterations, which fails the stage (correctly).
    // preAllocatedVUs must never exceed maxVUs, or k6 rejects the config (exit 104) above 4000 req/s.
    preAllocatedVUs: Math.min(400, Math.max(10, Math.ceil(rate / 10))),
    maxVUs: Math.min(400, Math.max(50, rate)),
    gracefulStop: '5s',
  };
  thresholds[`within_250ms{scenario:${name}}`] = ['rate>=0.99'];
  // always true: only here so k6 keeps per-stage p50/p95/p99 (it creates sub-metrics only for thresholds)
  thresholds[`http_req_duration{scenario:${name}}`] = ['max>=0'];
  thresholds[`http_req_failed{scenario:${name}}`] = ['rate<0.005'];
  thresholds[`dropped_iterations{scenario:${name}}`] = ['count<1'];
});

export const options = { scenarios, thresholds, discardResponseBodies: true, summaryTrendStats: ['p(50)', 'p(95)', 'p(99)', 'max'] };

export default function () {
  const res = http.get(TARGET, { timeout: '2s' });
  within.add(res.status !== 0 && res.timings.duration < 250);
}

// Short, stable summary (no remote jslib import: the pod has no internet egress).
// One line per stage, then (for a rising load) the highest rate that passed every threshold.
export function handleSummary(data) {
  const m = data.metrics;
  const ms = (v) => (v === undefined ? '-' : `${v.toFixed(1)}ms`);
  const pct = (v) => `${(v * 100).toFixed(2)}%`;
  let capacity = 0;
  let allPassedSoFar = true;
  const lines = ['STAGE      SENT     p50       p95       p99       <250ms    FAILED   DROPPED  RESULT'];
  RATES.forEach((rate, i) => {
    const s = `scenario:${stageName(rate, i)}`;
    const d = m[`http_req_duration{${s}}`] || { values: {} };
    const w = m[`within_250ms{${s}}`] || { values: {} };
    const f = m[`http_req_failed{${s}}`] || { values: {} };
    const dr = m[`dropped_iterations{${s}}`] || { values: { count: 0 } };
    const sent = (f.values.passes || 0) + (f.values.fails || 0);
    const inside = w.values.rate === undefined ? 0 : w.values.rate;
    const failed = f.values.rate || 0;
    const dropped = dr.values.count || 0;
    const pass = sent > 0 && inside >= 0.99 && failed < 0.005 && dropped < 1;
    if (pass && allPassedSoFar) capacity = rate; else allPassedSoFar = false;
    lines.push(`${String(rate).padEnd(4)} rps   ${String(sent).padEnd(8)} ${ms(d.values['p(50)']).padEnd(9)} ${ms(d.values['p(95)']).padEnd(9)} ${ms(d.values['p(99)']).padEnd(9)} ${pct(inside).padStart(7)}   ${pct(failed).padStart(6)}   ${String(dropped).padEnd(8)} ${pass ? 'PASS' : 'FAIL'}`);
  });
  // a capacity figure only makes sense for a rising load (not for the equal stages of a chaos run)
  const rising = RATES.every((r, i) => i === 0 || r > RATES[i - 1]);
  if (rising) lines.push(capacity > 0
    ? `CAPACITY: ${capacity} rps within the SLO (99% under 250 ms, < 0.5% failed, no dropped requests)`
    : 'CAPACITY: none of the tested rates met the SLO');
  return { stdout: lines.join('\n') + '\n' };
}
