#!/usr/bin/env node
// DeepOne TDX 通达信 7709 取数脚本：实时报价 + 基础财务指标 + K线摘要
// 用法: node tdx.cjs 300394 [600519 ...] [--kline N] [--full]
const { TdxClient, KlineCategory } = require('node-tdx-market');
const TZ = 8 * 3600 * 1000;
const args = process.argv.slice(2);
let klineCount = 20;
let full = false;
const syms = [];
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--kline') { klineCount = Math.min(500, Math.max(0, parseInt(args[++i] || '20', 10) || 0)); continue; }
  if (args[i] === '--full') { full = true; continue; }
  if (args[i].startsWith('--')) continue;
  for (const part of args[i].split(',')) { const s = part.trim(); if (s) syms.push(s); }
}
if (!syms.length) { console.error('usage: node tdx.cjs <symbol> [symbol ...] [--kline N] [--full]'); process.exit(2); }
function parseSym(input) {
  let s = String(input).trim(), ex = '';
  let m = /^(sh|sz|bj)(\d{6})$/i.exec(s);
  if (m) { ex = m[1].toUpperCase(); s = m[2]; }
  m = /^(\d{6})\.(SH|SZ|BJ)$/i.exec(s);
  if (m) { s = m[1]; ex = m[2].toUpperCase(); }
  if (!/^\d{6}$/.test(s)) throw new Error('invalid symbol: ' + input + ' (A股需6位代码，如 300394/600519/000858)');
  if (!ex) ex = ({ '6': 'SH', '5': 'SH', '9': 'SH', '0': 'SZ', '1': 'SZ', '3': 'SZ', '8': 'BJ', '4': 'BJ' })[s[0]] || '';
  if (!ex) throw new Error('cannot infer market for ' + input);
  return { code: s, market: ex, tdx: (ex === 'SH' ? 'sh' : ex === 'SZ' ? 'sz' : 'bj') + s, symbol: s + '.' + ex, mktNum: ex === 'SH' ? 1 : ex === 'SZ' ? 0 : 2 };
}
function r(v, n = 2) { if (v === null || v === undefined || Number.isNaN(Number(v))) return null; const p = Math.pow(10, n); return Math.round(Number(v) * p) / p; }
function nowStr() { return new Date(Date.now() + TZ).toISOString().slice(0, 19).replace('T', ' '); }
function parseFinance(b) {
  if (!b || b.length < 145) return null;
  const names = ['流通股本','省份','行业','更新日期','上市日期','总股本','国家股','发起人法人股','法人股','B股','H股','职工股','总资产','流动资产','固定资产','无形资产','股东人数','流动负债','长期负债','资本公积金','净资产','主营收入','主营利润','应收帐款','营业利润','投资收益','经营现金流','总现金流','存货','利润总额','税后利润','净利润','未分利润','保留1','保留2'];
  let pos = 2 + 1 + 6;
  const out = {};
  out[names[0]] = b.readFloatLE(pos);
  pos += 4 + 2 + 2 + 4 + 4;
  for (let i = 5; i < names.length; i++) { out[names[i]] = b.readFloatLE(pos); pos += 4; }
  return out;
}
function summarizeKline(bars, full) {
  if (!bars || !bars.length) return { count: 0 };
  const rows = bars.map((b) => ({
    date: new Date(b.time.getTime() + TZ).toISOString().slice(0, 10),
    open: r(b.open / 1000), high: r(b.high / 1000), low: r(b.low / 1000), close: r(b.close / 1000),
    volume_hand: b.volume, amount_yuan: r(b.amount / 1000),
  }));
  const closes = rows.map((x) => x.close);
  const ma = (n) => closes.length >= n ? r(closes.slice(-n).reduce((a, b) => a + b, 0) / n) : null;
  let hi = rows[0], lo = rows[0];
  for (const x of rows) { if (x.high > hi.high) hi = x; if (x.low < lo.low) lo = x; }
  const out = {
    count: rows.length, from: rows[0].date, to: rows[rows.length - 1].date,
    last: rows[rows.length - 1],
    recent: rows.slice(-5).map((x) => [x.date, x.open, x.high, x.low, x.close, x.volume_hand]),
    recent_format: '[date, open, high, low, close, volume_hand]',
    ma5: ma(5), ma10: ma(10), ma20: ma(20), ma60: ma(60),
    period_high: { date: hi.date, price: hi.high },
    period_low: { date: lo.date, price: lo.low },
  };
  if (full) out.bars = rows;
  return out;
}
async function fetchOne(client, sym, klineCount, full) {
  const quotes = await client.getQuote(sym.tdx);
  const q = Array.isArray(quotes) ? quotes[0] : null;
  if (!q || !q.price) throw new Error('empty quote for ' + sym.symbol);
  const price = q.price / 1000, lastClose = q.lastClose / 1000;
  let fin = null;
  try {
    const data = Buffer.alloc(9);
    data.writeUInt16LE(1, 0); data.writeUInt8(sym.mktNum, 2); data.write(sym.code, 3, 6, 'ascii');
    const res = await client.sendCommand({ control: 0x1f, type: 16, data });
    fin = parseFinance(res.data);
  } catch (e) { fin = null; }
  let kline = { count: 0 };
  if (klineCount > 0) {
    try {
      const kl = await client.getKline({ code: sym.tdx, category: KlineCategory.Day, start: 0, count: klineCount });
      kline = summarizeKline(kl.bars || [], full);
    } catch (e) { kline = { count: 0, error: String(e && e.message || e) }; }
  }
  const out = {
    symbol: sym.symbol, name: q.name || undefined, source: 'tdx7709', fetched_at: nowStr(),
    price: r(price), open: r(q.open / 1000), high: r(q.high / 1000), low: r(q.low / 1000),
    last_close: r(lastClose), change_pct: lastClose ? r(((price - lastClose) / lastClose) * 100) : null,
    volume_hand: q.volume, amount_yuan: r(q.amount / 1000),
    bid1: q.bid && q.bid[0] ? { price: r(q.bid[0].price / 1000), volume: q.bid[0].volume } : null,
    ask1: q.ask && q.ask[0] ? { price: r(q.ask[0].price / 1000), volume: q.ask[0].volume } : null,
  };
  if (fin) {
    const shares = fin['总股本'] || 0, fshares = fin['流通股本'] || 0;
    const mcap = shares > 0 ? price * shares * 1e4 / 1e8 : null;
    out.finance = {
      total_shares_wan: r(shares), float_shares_wan: r(fshares),
      market_cap_yi: r(mcap), float_market_cap_yi: fshares > 0 ? r(price * fshares * 1e4 / 1e8) : r(mcap),
      pe_tdx: mcap && fin['净利润'] > 0 ? r(mcap * 1e8 / (fin['净利润'] * 1000)) : null,
      pe_note: '按通达信财务净利润计算',
      total_assets_yi: r(fin['总资产'] / 1e5), net_assets_yi: r(fin['净资产'] / 1e5),
      revenue_yi: r(fin['主营收入'] / 1e5), main_profit_yi: r(fin['主营利润'] / 1e5),
      operating_profit_yi: r(fin['营业利润'] / 1e5), total_profit_yi: r(fin['利润总额'] / 1e5),
      net_profit_yi: r(fin['净利润'] / 1e5),
    };
  }
  out.kline = kline;
  return out;
}
(async () => {
  const parsed = syms.map(parseSym);
  const client = new TdxClient({ autoReconnect: false, connectTimeout: 3000, requestTimeout: 5000 });
  client.on('error', () => {});
  try {
    await client.connect();
    const results = [];
    for (const sym of parsed) {
      try { results.push(await fetchOne(client, sym, klineCount, full)); }
      catch (e) { results.push({ symbol: sym.symbol, source: 'tdx7709', error: String(e && e.message || e) }); }
    }
    console.log(JSON.stringify(results.length === 1 ? results[0] : results));
  } catch (e) {
    console.error(JSON.stringify({ source: 'tdx7709', error: String(e && e.message || e) }));
    process.exit(1);
  } finally { try { client.destroy(); } catch (e) {} }
})();
