// Pure data parsing, sanitization, and formatting layer for Energy Watcher.
// Loads identically in Quickshell (`import "Model.js" as Model`) and Node.js.

var DEFAULT_CLD_FACTOR = 51.5

function clean(value, max) {
  var s = String(value === undefined || value === null ? "" : value)
  s = s.replace(/[<>]/g, "").replace(/[\x00-\x1f\x7f]/g, "")
  var cap = max || 64
  return s.length > cap ? s.slice(0, cap) : s
}

function isFiniteNum(v) {
  return typeof v === "number" && isFinite(v)
}

function resolveCldFactor(rawFactor) {
  var n = Number(rawFactor)
  if (!isFiniteNum(n) || n <= 0 || n > 200) return DEFAULT_CLD_FACTOR
  return n
}

function formatNumber(val, decimals) {
  if (!isFiniteNum(val)) return "--"
  return val.toFixed(decimals)
}

function formatChange(pct) {
  if (!isFiniteNum(pct)) return ""
  var sign = pct > 0 ? "+" : ""
  return sign + pct.toFixed(2) + "%"
}

function emptyState() {
  return {
    ok: false,
    updatedAt: "",
    cldDate: "",
    cldFactor: DEFAULT_CLD_FACTOR,
    jkm: null,
    cld: null,
    cldRmb: null,
    henry: null,
    ttf: null,
    wti: null,
    brent: null,
    spread: null,
    cny: null,
    sources: [],
    gasRows: [],
    oilRows: []
  }
}

function normalizeMetric(raw, decimals) {
  if (!raw || typeof raw !== "object") return null
  var price = Number(raw.price)
  if (!isFiniteNum(price) || price <= 0) return null
  var changePct = raw.change_pct !== undefined && raw.change_pct !== null
    ? Number(raw.change_pct)
    : NaN
  return {
    price: price,
    priceText: formatNumber(price, decimals),
    changePct: isFiniteNum(changePct) ? changePct : null,
    changeText: isFiniteNum(changePct) ? formatChange(changePct) : "",
    direction: isFiniteNum(changePct) ? (changePct > 0.005 ? 1 : (changePct < -0.005 ? -1 : 0)) : 0,
    source: clean(raw.source || "", 24),
    asOf: clean(raw.as_of || "", 20)
  }
}

function makeRow(name, metric, unit, extra) {
  var row = {
    name: clean(name, 32),
    priceText: metric ? clean(metric.priceText, 16) : "--",
    unit: clean(unit, 16),
    changeText: metric ? clean(metric.changeText, 12) : "",
    direction: metric ? metric.direction : 0,
    source: metric ? clean(metric.source, 24) : "",
    isCld: false,
    altPriceText: "",
    altUnit: ""
  }
  if (extra) {
    for (var k in extra) {
      if (Object.prototype.hasOwnProperty.call(extra, k)) row[k] = extra[k]
    }
  }
  return row
}

function buildSpreadMetric(brent, wti) {
  if (!brent || !wti) return null
  var diff = brent.price - wti.price
  if (!isFiniteNum(diff)) return null
  var changePct = null
  if (isFiniteNum(brent.changePct) && isFiniteNum(wti.changePct)) {
    var prevBrent = brent.price / (1 + brent.changePct / 100.0)
    var prevWti = wti.price / (1 + wti.changePct / 100.0)
    var prevDiff = prevBrent - prevWti
    if (isFiniteNum(prevDiff) && Math.abs(prevDiff) >= 0.05) {
      changePct = ((diff - prevDiff) / Math.abs(prevDiff)) * 100.0
    }
  }
  return {
    price: diff,
    priceText: formatNumber(diff, 2),
    changePct: isFiniteNum(changePct) ? changePct : null,
    changeText: isFiniteNum(changePct) ? formatChange(changePct) : "",
    direction: isFiniteNum(changePct) ? (changePct > 0.005 ? 1 : (changePct < -0.005 ? -1 : 0)) : 0,
    source: "calc",
    asOf: ""
  }
}

function buildRows(state) {
  var cldRmb = null
  if (state.cld && state.cny) {
    var rmbVal = state.cld.price * state.cny.price * state.cldFactor
    if (isFiniteNum(rmbVal) && rmbVal > 0) {
      cldRmb = {
        price: rmbVal,
        priceText: Math.round(rmbVal).toString(),
        changePct: null,
        changeText: "",
        direction: 0,
        source: "calc",
        asOf: state.cld.asOf
      }
    }
  }
  state.cldRmb = cldRmb
  state.spread = buildSpreadMetric(state.brent, state.wti)

  var cldLabel = state.cny ? ("CLD - " + formatNumber(state.cny.price, 2) + " |") : "CLD |"
  state.gasRows = [
    makeRow("JKM", state.jkm, "USD/MMBtu"),
    makeRow(cldLabel, state.cld, "USD/MMBtu", {
      isCld: true,
      altPriceText: cldRmb ? clean(cldRmb.priceText, 16) : "--",
      altUnit: "元/吨"
    }),
    makeRow("HH", state.henry, "USD/MMBtu"),
    makeRow("TTF", state.ttf, "EUR/MWh")
  ]
  state.oilRows = [
    makeRow("WTI", state.wti, "USD/Bbl"),
    makeRow("Brent", state.brent, "USD/Bbl"),
    makeRow("Spread", state.spread, "USD/Bbl")
  ]
  return state
}

function parseSnapshot(rawText, rawCldFactor) {
  var data
  try {
    data = JSON.parse(String(rawText || ""))
  } catch (e) {
    return null
  }
  if (!data || typeof data !== "object") return null

  var jkm = normalizeMetric(data.jkm, 3)
  var cld = normalizeMetric(data.cld, 3)
  var henry = normalizeMetric(data.henry, 3)
  var ttf = normalizeMetric(data.ttf, 3)
  var wti = normalizeMetric(data.wti, 2)
  var brent = normalizeMetric(data.brent, 2)
  var cny = normalizeMetric(data.cny, 4)

  if (!jkm && !cld && !henry && !ttf && !wti && !brent) return null

  var sourceMap = {}
  var all = [jkm, cld, henry, ttf, wti, brent, cny]
  for (var i = 0; i < all.length; i++) {
    if (all[i] && all[i].source) sourceMap[all[i].source] = true
  }

  var state = {
    ok: true,
    updatedAt: clean(data.updated_at || "", 24),
    cldDate: cld ? cld.asOf : "",
    cldFactor: resolveCldFactor(rawCldFactor),
    jkm: jkm,
    cld: cld,
    cldRmb: null,
    henry: henry,
    ttf: ttf,
    wti: wti,
    brent: brent,
    spread: null,
    cny: cny,
    sources: Object.keys(sourceMap),
    gasRows: [],
    oilRows: []
  }
  return buildRows(state)
}

function withCldFactor(state, rawCldFactor) {
  if (!state || !state.ok) return state
  var nextFactor = resolveCldFactor(rawCldFactor)
  if (state.cldFactor === nextFactor) return state
  var copy = {
    ok: state.ok,
    updatedAt: state.updatedAt,
    cldDate: state.cldDate,
    cldFactor: nextFactor,
    jkm: state.jkm,
    cld: state.cld,
    cldRmb: null,
    henry: state.henry,
    ttf: state.ttf,
    wti: state.wti,
    brent: state.brent,
    spread: state.spread,
    cny: state.cny,
    sources: state.sources,
    gasRows: [],
    oilRows: []
  }
  return buildRows(copy)
}

// Fixed-width JKM bar label so the bar slot never jitters.
function pillText(state, compact, vertical) {
  var metric = state && state.ok ? (state.jkm || state.cld) : null
  if (vertical) {
    return metric ? clean(metric.price.toFixed(1), 8) : "JKM"
  }
  if (!metric) {
    return compact ? "J --.-" : "JKM --.--"
  }
  if (compact) {
    return clean("J " + metric.price.toFixed(1), 16)
  }
  return clean("JKM " + metric.price.toFixed(2), 16)
}

function tooltipText(state, loading) {
  if (!state || !state.ok) {
    return loading ? "Energy Watcher: Updating..." : "Energy Watcher: Click to open"
  }
  var lines = []
  if (state.jkm) lines.push("JKM: " + state.jkm.priceText + " USD/MMBtu")
  if (state.brent) lines.push("Brent: " + state.brent.priceText + " USD/Bbl")
  if (state.spread) lines.push("Spread: " + state.spread.priceText + " USD/Bbl")
  if (state.cld) lines.push("CLD: " + state.cld.priceText + " USD/MMBtu")
  if (state.cldRmb) lines.push("CLD (×" + state.cldFactor + "): " + state.cldRmb.priceText + " 元/吨")
  return clean(lines.join("\n"), 240)
}

if (typeof module !== "undefined") {
  module.exports = {
    DEFAULT_CLD_FACTOR: DEFAULT_CLD_FACTOR,
    clean: clean,
    resolveCldFactor: resolveCldFactor,
    emptyState: emptyState,
    parseSnapshot: parseSnapshot,
    withCldFactor: withCldFactor,
    pillText: pillText,
    tooltipText: tooltipText
  }
}
