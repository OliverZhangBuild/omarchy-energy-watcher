// Pure data parsing, sanitization, and formatting layer for Energy Watcher.
// Loads identically in Quickshell (`import "Model.js" as Model`) and Node.js.

var CLD_TON_FACTOR = 51.5

function clean(value, max) {
  var s = String(value === undefined || value === null ? "" : value)
  s = s.replace(/[<>]/g, "").replace(/[\x00-\x1f\x7f]/g, "")
  var cap = max || 64
  return s.length > cap ? s.slice(0, cap) : s
}

function isFiniteNum(v) {
  return typeof v === "number" && isFinite(v)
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
    jkm: null,
    cld: null,
    cldRmb: null,
    henry: null,
    ttf: null,
    wti: null,
    brent: null,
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

function parseSnapshot(rawText) {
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

  // Require at least one valid quote to overwrite last-good state.
  if (!jkm && !cld && !henry && !ttf && !wti && !brent) return null

  var cldRmb = null
  if (cld && cny) {
    var rmbVal = cld.price * cny.price * CLD_TON_FACTOR
    if (isFiniteNum(rmbVal) && rmbVal > 0) {
      cldRmb = {
        price: rmbVal,
        priceText: Math.round(rmbVal).toString(),
        changePct: cld.changePct,
        changeText: cld.changeText,
        direction: cld.direction,
        source: "calc",
        asOf: cld.asOf
      }
    }
  }

  var sourceMap = {}
  var all = [jkm, cld, henry, ttf, wti, brent, cny]
  for (var i = 0; i < all.length; i++) {
    if (all[i] && all[i].source) sourceMap[all[i].source] = true
  }
  var sources = Object.keys(sourceMap)

  var gasRows = [
    makeRow("LNG JKM", jkm, "USD/MMBtu"),
    makeRow("CLD 中国到岸 (USD)", cld, "USD/MMBtu"),
    makeRow("CLD 中国到岸 (RMB)", cldRmb, "元/吨"),
    makeRow("Henry Hub", henry, "USD/MMBtu"),
    makeRow("Dutch TTF", ttf, "EUR/MWh")
  ]

  var oilRows = [
    makeRow("WTI Crude", wti, "USD/Bbl"),
    makeRow("Brent Crude", brent, "USD/Bbl"),
    makeRow("USD / CNY", cny, "")
  ]

  return {
    ok: true,
    updatedAt: clean(data.updated_at || "", 24),
    cldDate: cld ? cld.asOf : "",
    jkm: jkm,
    cld: cld,
    cldRmb: cldRmb,
    henry: henry,
    ttf: ttf,
    wti: wti,
    brent: brent,
    cny: cny,
    sources: sources,
    gasRows: gasRows,
    oilRows: oilRows
  }
}

function makeRow(name, metric, unit) {
  return {
    name: clean(name, 32),
    priceText: metric ? clean(metric.priceText, 16) : "--",
    unit: clean(unit, 16),
    changeText: metric ? clean(metric.changeText, 12) : "",
    direction: metric ? metric.direction : 0,
    source: metric ? clean(metric.source, 24) : ""
  }
}

function pillText(state, compact, vertical, loading) {
  if (vertical) {
    if (!state || !state.ok || !state.jkm) return loading ? "…" : "LNG"
    return clean(state.jkm.price.toFixed(1), 8)
  }
  if (!state || !state.ok) {
    return loading ? "LNG: …" : "LNG: --"
  }
  var mainVal = state.jkm ? state.jkm.priceText : (state.cld ? state.cld.priceText : "--")
  var prefix = state.jkm ? "LNG" : (state.cld ? "CLD" : "LNG")
  if (compact) {
    var shortVal = state.jkm ? state.jkm.price.toFixed(2) : (state.cld ? state.cld.price.toFixed(2) : "--")
    return clean(prefix + " " + shortVal, 24)
  }
  return clean(prefix + ": " + mainVal + " USD/MMBtu", 32)
}

function tooltipText(state, loading) {
  if (!state || !state.ok) {
    return loading ? "Energy Watcher: Loading market prices..." : "Energy Watcher: Click to open"
  }
  var lines = []
  if (state.jkm) lines.push("JKM: " + state.jkm.priceText + " USD/MMBtu")
  if (state.cld) lines.push("CLD: " + state.cld.priceText + " USD/MMBtu")
  if (state.cldRmb) lines.push("CLD RMB: " + state.cldRmb.priceText + " 元/吨")
  if (state.brent) lines.push("Brent: " + state.brent.priceText + " USD/Bbl")
  if (state.updatedAt) lines.push("Updated: " + state.updatedAt)
  return clean(lines.join("\n"), 240)
}

if (typeof module !== "undefined") {
  module.exports = {
    CLD_TON_FACTOR: CLD_TON_FACTOR,
    clean: clean,
    emptyState: emptyState,
    parseSnapshot: parseSnapshot,
    pillText: pillText,
    tooltipText: tooltipText
  }
}
