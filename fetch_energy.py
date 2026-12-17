#!/usr/bin/env python3
"""Concurrent, zero-dependency energy market quote fetcher for Omarchy Energy Watcher.

Multi-source failover architecture (Python 3 stdlib only, no Playwright, no pip deps):
  1. Primary global batch: TradingView Scanner API (JKM, Henry Hub, TTF, WTI, Brent, USD/CNY)
  2. China CLD official:   SHPGX direct JSON API (list9 GET -> dataList POST)
  3. Regional fallbacks:   Sina Finance (WTI, Brent), OilPriceAPI (TTF, Brent, WTI),
                           Frankfurter & open.er-api.com (USD/CNY),
                           Yahoo Finance v8 chart API (query1 -> query2)
"""

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
import json
import os
import re
import ssl
import sys
import urllib.error
import urllib.parse
import urllib.request

TIMEOUT_SEC = 8
MAX_BYTES = 512 * 1024  # 512 KB cap per HTTP response
USER_AGENT = os.environ.get("ENERGY_WATCHER_UA", "Mozilla/5.0")
SSL_CTX = ssl.create_default_context()


def http_get(url, headers=None, timeout=TIMEOUT_SEC, encoding="utf-8"):
    req_headers = {"User-Agent": USER_AGENT, "Accept": "application/json,text/html,*/*"}
    if headers:
        req_headers.update(headers)
    req = urllib.request.Request(url, headers=req_headers, method="GET")
    with urllib.request.urlopen(req, context=SSL_CTX, timeout=timeout) as resp:
        data = resp.read(MAX_BYTES + 1)
        if len(data) > MAX_BYTES:
            raise ValueError("Response exceeded byte cap")
        return data.decode(encoding, errors="ignore")


def http_post_json(url, payload, headers=None, timeout=TIMEOUT_SEC):
    req_headers = {
        "User-Agent": USER_AGENT,
        "Content-Type": "application/json",
        "Accept": "application/json,*/*",
    }
    if headers:
        req_headers.update(headers)
    encoded = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(url, data=encoded, headers=req_headers, method="POST")
    with urllib.request.urlopen(req, context=SSL_CTX, timeout=timeout) as resp:
        data = resp.read(MAX_BYTES + 1)
        if len(data) > MAX_BYTES:
            raise ValueError("Response exceeded byte cap")
        return data.decode("utf-8", errors="ignore")


def http_post_form(url, form_dict, headers=None, timeout=TIMEOUT_SEC):
    req_headers = {
        "User-Agent": USER_AGENT,
        "Content-Type": "application/x-www-form-urlencoded",
        "Accept": "application/json,*/*",
    }
    if headers:
        req_headers.update(headers)
    encoded = urllib.parse.urlencode(form_dict).encode("utf-8")
    req = urllib.request.Request(url, data=encoded, headers=req_headers, method="POST")
    with urllib.request.urlopen(req, context=SSL_CTX, timeout=timeout) as resp:
        data = resp.read(MAX_BYTES + 1)
        if len(data) > MAX_BYTES:
            raise ValueError("Response exceeded byte cap")
        return data.decode("utf-8", errors="ignore")


def _calc_change_pct(price, prev):
    if price is None or prev is None or prev <= 0:
        return None
    return round(((price - prev) / prev) * 100.0, 2)


def fetch_tradingview_batch():
    """Fetch JKM, Henry Hub, TTF, WTI, Brent, and USD/CNY in one fast JSON POST."""
    tickers = [
        "NYMEX:JKM1!",
        "NYMEX:NG1!",
        "ICEENDEX:TFM1!",
        "NYMEX:CL1!",
        "TVC:USOIL",
        "ICEEUR:BRN1!",
        "TVC:UKOIL",
        "FX_IDC:USDCNY",
    ]
    out = {}
    try:
        body = http_post_json(
            "https://scanner.tradingview.com/global/scan",
            {"symbols": {"tickers": tickers}, "columns": ["close", "change"]},
        )
        data = json.loads(body)
        by_sym = {}
        for item in data.get("data") or []:
            sym = item.get("s")
            vals = item.get("d") or []
            if len(vals) >= 1 and isinstance(vals[0], (int, float)) and vals[0] > 0:
                chg = round(float(vals[1]), 2) if len(vals) >= 2 and isinstance(vals[1], (int, float)) else None
                by_sym[sym] = {
                    "price": round(float(vals[0]), 4),
                    "change_pct": chg,
                    "source": "TradingView",
                }

        mapping = {
            "jkm": ("NYMEX:JKM1!",),
            "henry": ("NYMEX:NG1!",),
            "ttf": ("ICEENDEX:TFM1!",),
            "wti": ("NYMEX:CL1!", "TVC:USOIL"),
            "brent": ("ICEEUR:BRN1!", "TVC:UKOIL"),
            "cny": ("FX_IDC:USDCNY",),
        }
        for key, candidates in mapping.items():
            for sym in candidates:
                if sym in by_sym:
                    out[key] = by_sym[sym]
                    break
    except Exception:
        pass
    return out


def fetch_shpgx_cld():
    """Fetch official China LNG DES (CLD) price from SHPGX without Playwright."""
    try:
        body = http_get(
            "https://www.shpgx.com/marketzhishu/list9",
            headers={"Referer": "https://www.shpgx.com/html/zgjkxhLNGdajg.html"},
        )
        data = json.loads(body)
        prices_raw = [x.strip() for x in str(data.get("BASEPRICE_petrol", "")).split(",") if x.strip()]
        dates_raw = [x.strip() for x in str(data.get("DATA_petrol", "")).split(",") if x.strip()]
        valid = []
        for idx, p_str in enumerate(prices_raw):
            try:
                val = float(p_str)
                if val > 0:
                    dt = dates_raw[idx] if idx < len(dates_raw) else ""
                    valid.append((val, dt))
            except ValueError:
                continue
        if valid:
            latest_val, latest_date = valid[-1]
            prev_val = valid[-2][0] if len(valid) >= 2 else None
            return {
                "price": round(latest_val, 3),
                "change_pct": _calc_change_pct(latest_val, prev_val),
                "as_of": latest_date,
                "source": "SHPGX",
            }
    except Exception:
        pass

    try:
        body = http_post_form(
            "https://www.shpgx.com/marketzhishu/dataList",
            {"zhishukind": "9", "area": "22", "starttime": "", "endtime": "", "start": "0", "length": "2"},
            headers={"Referer": "https://www.shpgx.com/html/zgjkxhLNGdajg.html"},
        )
        data = json.loads(body)
        rows = data.get("root") or []
        if rows:
            first_prices = [float(x) for x in str(rows[0].get("tradeprice", "")).split(",") if x.strip()]
            if first_prices and first_prices[0] > 0:
                latest_val = first_prices[0]
                prev_val = None
                if len(rows) >= 2:
                    second_prices = [float(x) for x in str(rows[1].get("tradeprice", "")).split(",") if x.strip()]
                    if second_prices and second_prices[0] > 0:
                        prev_val = second_prices[0]
                return {
                    "price": round(latest_val, 3),
                    "change_pct": _calc_change_pct(latest_val, prev_val),
                    "as_of": str(rows[0].get("strdate", "")),
                    "source": "SHPGX",
                }
    except Exception:
        pass

    return None


def fetch_sina_oil():
    """Fallback for WTI & Brent from Sina Finance international futures."""
    out = {}
    try:
        body = http_get(
            "https://hq.sinajs.cn/list=hf_CL,hf_OIL",
            headers={"Referer": "https://finance.sina.com.cn"},
            encoding="gbk",
        )
        for line in body.splitlines():
            m = re.search(r'hq_str_(hf_CL|hf_OIL)="([^"]+)"', line)
            if not m:
                continue
            code, raw = m.group(1), m.group(2)
            parts = raw.split(",")
            if len(parts) >= 8:
                try:
                    price = float(parts[0])
                    prev = float(parts[7])
                    if price > 0:
                        key = "wti" if code == "hf_CL" else "brent"
                        out[key] = {
                            "price": round(price, 3),
                            "change_pct": _calc_change_pct(price, prev),
                            "source": "Sina",
                        }
                except ValueError:
                    continue
    except Exception:
        pass
    return out


def fetch_oilpriceapi(slug, min_val=1.0, max_val=500.0):
    """Fallback from OilPriceAPI public live pages."""
    try:
        html = http_get(f"https://www.oilpriceapi.com/live/{slug}")
        m = re.search(r'"price"[:\s"]+([0-9]+\.[0-9]+)|(?:€|\$)([0-9]{1,3}\.[0-9]{2,3})', html)
        if m:
            raw = m.group(1) or m.group(2)
            val = float(raw)
            if min_val < val < max_val:
                return {"price": round(val, 3), "change_pct": None, "source": "OilPriceAPI"}
    except Exception:
        pass
    return None


def fetch_yahoo(symbol):
    """Fallback from Yahoo Finance v8 chart API with query1 -> query2 failover."""
    encoded = urllib.parse.quote(symbol, safe="")
    for host in ("query1.finance.yahoo.com", "query2.finance.yahoo.com"):
        url = f"https://{host}/v8/finance/chart/{encoded}?interval=1d&range=5d"
        try:
            body = http_get(url)
            payload = json.loads(body)
            results = payload.get("chart", {}).get("result") or []
            if not results:
                continue
            res = results[0]
            meta = res.get("meta") or {}
            closes = [
                float(x)
                for x in (res.get("indicators", {}).get("quote") or [{}])[0].get("close", [])
                if isinstance(x, (int, float)) and x > 0
            ]
            price = meta.get("regularMarketPrice")
            if isinstance(price, (int, float)) and price > 0:
                price = float(price)
            elif closes:
                price = closes[-1]
            else:
                continue

            prev = meta.get("previousClose") or meta.get("chartPreviousClose")
            if isinstance(prev, (int, float)) and prev > 0:
                prev = float(prev)
                if meta.get("regularMarketPrice") is None and len(closes) >= 2:
                    prev = closes[-2]
            elif len(closes) >= 2:
                prev = closes[-2]
            else:
                prev = None

            return {
                "price": round(price, 4),
                "change_pct": _calc_change_pct(price, prev),
                "source": "Yahoo",
            }
        except Exception:
            continue
    return None


def fetch_usdcny_fallback():
    """Fallback for USD/CNY: Frankfurter -> open.er-api.com -> Yahoo CNY=X."""
    try:
        body = http_get("https://api.frankfurter.dev/v2/rate/usd/cny")
        rate = float(json.loads(body).get("rate", 0))
        if 4.0 < rate < 12.0:
            return {"price": round(rate, 4), "change_pct": None, "source": "Frankfurter"}
    except Exception:
        pass

    try:
        body = http_get("https://open.er-api.com/v6/latest/USD")
        rate = float((json.loads(body).get("rates") or {}).get("CNY", 0))
        if 4.0 < rate < 12.0:
            return {"price": round(rate, 4), "change_pct": None, "source": "ER-API"}
    except Exception:
        pass

    return fetch_yahoo("CNY=X")


def main():
    result = {
        "updated_at": datetime.now().strftime("%m-%d %H:%M"),
        "jkm": None,
        "cld": None,
        "henry": None,
        "ttf": None,
        "wti": None,
        "brent": None,
        "cny": None,
    }

    # Phase 1: run TradingView global batch + SHPGX CLD concurrently (2 requests cover all 7 quotes)
    with ThreadPoolExecutor(max_workers=2) as pool:
        tv_fut = pool.submit(fetch_tradingview_batch)
        cld_fut = pool.submit(fetch_shpgx_cld)
        try:
            tv_data = tv_fut.result(timeout=TIMEOUT_SEC + 2)
            for k, v in tv_data.items():
                result[k] = v
        except Exception:
            pass
        try:
            result["cld"] = cld_fut.result(timeout=TIMEOUT_SEC + 2)
        except Exception:
            pass

    # Phase 2: fill any missing quotes via targeted regional & secondary fallbacks
    missing = [k for k in ("jkm", "henry", "ttf", "wti", "brent", "cny") if result[k] is None]
    if missing:
        fallback_tasks = {}
        if "wti" in missing or "brent" in missing:
            fallback_tasks["sina_oil"] = fetch_sina_oil
        if "jkm" in missing:
            fallback_tasks["jkm"] = lambda: fetch_yahoo("JKM=F")
        if "henry" in missing:
            fallback_tasks["henry"] = lambda: fetch_yahoo("NG=F")
        if "ttf" in missing:
            fallback_tasks["ttf"] = lambda: fetch_oilpriceapi("dutch-ttf-gas-price") or fetch_yahoo("TTF=F")
        if "cny" in missing:
            fallback_tasks["cny"] = fetch_usdcny_fallback

        with ThreadPoolExecutor(max_workers=len(fallback_tasks)) as pool:
            futs = {k: pool.submit(fn) for k, fn in fallback_tasks.items()}
            for k, fut in futs.items():
                try:
                    val = fut.result(timeout=TIMEOUT_SEC + 2)
                    if k == "sina_oil" and isinstance(val, dict):
                        for oil_k in ("wti", "brent"):
                            if result[oil_k] is None and oil_k in val:
                                result[oil_k] = val[oil_k]
                    elif val is not None and result[k] is None:
                        result[k] = val
                except Exception:
                    pass

        # Last-resort OilPriceAPI / Yahoo for WTI/Brent if Sina also missed
        if result["wti"] is None:
            result["wti"] = fetch_oilpriceapi("wti-crude-oil-price") or fetch_yahoo("CL=F")
        if result["brent"] is None:
            result["brent"] = fetch_oilpriceapi("brent-crude-oil-price") or fetch_yahoo("BZ=F")

    sys.stdout.write(json.dumps(result, ensure_ascii=False))
    sys.stdout.flush()


if __name__ == "__main__":
    main()
