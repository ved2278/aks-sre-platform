// Step load test for podinfo: one constant-arrival-rate stage per target rate, run back to back.
// Each stage has its own thresholds, so the summary shows which rates stay inside the latency SLO
// (95% of requests under 250 ms, same target as the SLO rules) and the error budget (under 1% failed).
import http from 'k6/http';

const RATES = (__ENV.STAGES || '50,100,200,400,800').split(',').map(Number);
const SECONDS = Number(__ENV.STAGE_SECONDS || 120);
const TARGET = __ENV.TARGET || 'http://podinfo.demo.svc.cluster.local:9898/';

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
  thresholds[`http_req_duration{scenario:${name}}`] = ['p(95)<250'];
  thresholds[`http_req_failed{scenario:${name}}`] = ['rate<0.01'];
  thresholds[`dropped_iterations{scenario:${name}}`] = ['count<1'];
});

export const options = { scenarios, thresholds, discardResponseBodies: true, summaryTrendStats: ['p(50)', 'p(95)', 'p(99)', 'max'] };

export default function () {
  http.get(TARGET, { timeout: '2s' });
}

// Short, stable summary (no remote jslib import: the pod has no internet egress).
// One line per stage, then the highest rate that passed every threshold.
export function handleSummary(data) {
  const m = data.metrics;
  const ms = (v) => (v === undefined ? '-' : `${v.toFixed(1)}ms`);
  let capacity = 0;
  let allPassedSoFar = true;
  const lines = ['STAGE      SENT     p50       p95       p99       FAILED   DROPPED  RESULT'];
  RATES.forEach((rate, i) => {
    const s = `scenario:${stageName(rate, i)}`;
    const d = m[`http_req_duration{${s}}`] || { values: {} };
    const f = m[`http_req_failed{${s}}`] || { values: {} };
    const dr = m[`dropped_iterations{${s}}`] || { values: { count: 0 } };
    const sent = (f.values.passes || 0) + (f.values.fails || 0);
    const failed = f.values.rate || 0;
    const dropped = dr.values.count || 0;
    const pass = [d, f, dr].every((x) => Object.values(x.thresholds || {}).every((t) => t.ok !== false))
      && sent > 0 && (d.values['p(95)'] || 0) < 250 && failed < 0.01 && dropped < 1;
    if (pass && allPassedSoFar) capacity = rate; else allPassedSoFar = false;
    lines.push(`${String(rate).padEnd(4)} rps   ${String(sent).padEnd(8)} ${ms(d.values['p(50)']).padEnd(9)} ${ms(d.values['p(95)']).padEnd(9)} ${ms(d.values['p(99)']).padEnd(9)} ${(failed * 100).toFixed(2).padStart(5)}%   ${String(dropped).padEnd(8)} ${pass ? 'PASS' : 'FAIL'}`);
  });
  // a capacity figure only makes sense for a rising load (not for the equal stages of a chaos run)
  const rising = RATES.every((r, i) => i === 0 || r > RATES[i - 1]);
  if (rising) lines.push(capacity > 0
    ? `CAPACITY: ${capacity} rps within the SLO (p95 < 250 ms, < 1% failed, no dropped requests)`
    : 'CAPACITY: none of the tested rates met the SLO');
  return { stdout: lines.join('\n') + '\n' };
}
