#!/usr/bin/env python3
"""Concurrent, zero-dependency energy market quote fetcher for Omarchy Energy Watcher.

Fetches live quotes with automatic multi-source failover using only Python 3 stdlib:
  - JKM LNG (USD/MMBtu): Yahoo Finance JKM=F (query1 -> query2)
  - CLD China Landed LNG (USD/MMBtu): SHPGX list9 GET -> SHPGX dataList POST
  - Henry Hub (USD/MMBtu): Yahoo Finance NG=F (query1 -> query2)
  - Dutch TTF (EUR/MWh): Yahoo Finance TTF=F (query1 -> query2) -> OilPriceAPI live page
  - WTI Crude (USD/Bbl): Yahoo Finance CL=F (query1 -> query2)
  - Brent Crude (USD/Bbl): Yahoo Finance BZ=F (query1 -> query2)
  - USD/CNY FX: Yahoo Finance CNY=X (query1 -> query2) -> Frankfurter API -> open.er-api.com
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
USER_AGENT = os.environ.get("ENERGY_WATCHER_UA", "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
SSL_CTX = ssl.create_default_context()


def http_get(url, headers=None, timeout=TIMEOUT_SEC):
    req_headers = {"User-Agent": USER_AGENT, "Accept": "application/json,text/html,*/*"}
    if headers:
        req_headers.update(headers)
    req = urllib.request.Request(url, headers=req_headers, method="GET")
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


def fetch_yahoo(symbol):
    """Fetch quote from Yahoo Finance v8 chart API with query1 -> query2 failover."""
    encoded = urllib.parse.quote(symbol, safe="")
    hosts = ("query1.finance.yahoo.com", "query2.finance.yahoo.com")
    for host in hosts:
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
                # For contracts like JKM=F where regularMarketPrice is null and closes has the latest bar,
                # prefer the second-to-last close when available.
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


def fetch_shpgx_cld():
    """Fetch official China LNG DES (CLD) price from SHPGX without Playwright."""
    # Primary: lightweight GET JSON time series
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

    # Fallback: SHPGX dataList POST endpoint (zhishukind=9, area=22)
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


def fetch_ttf():
    """Fetch Dutch TTF (EUR/MWh): Yahoo TTF=F -> OilPriceAPI live page."""
    quote = fetch_yahoo("TTF=F")
    if quote:
        return quote
    try:
        html = http_get("https://www.oilpriceapi.com/live/dutch-ttf-gas-price")
        m = re.search(r"(?:€|EUR\s*)([0-9]{1,3}\.[0-9]{2,3})", html)
        if m:
            val = float(m.group(1))
            if 1.0 < val < 500.0:
                return {"price": round(val, 3), "change_pct": None, "source": "OilPriceAPI"}
    except Exception:
        pass
    return None


def fetch_usdcny():
    """Fetch USD/CNY rate: Yahoo CNY=X -> Frankfurter -> open.er-api.com."""
    quote = fetch_yahoo("CNY=X")
    if quote:
        return quote

    try:
        body = http_get("https://api.frankfurter.dev/v2/rate/usd/cny")
        data = json.loads(body)
        rate = float(data.get("rate", 0))
        if 4.0 < rate < 12.0:
            return {"price": round(rate, 4), "change_pct": None, "source": "Frankfurter"}
    except Exception:
        pass

    try:
        body = http_get("https://open.er-api.com/v6/latest/USD")
        data = json.loads(body)
        rate = float((data.get("rates") or {}).get("CNY", 0))
        if 4.0 < rate < 12.0:
            return {"price": round(rate, 4), "change_pct": None, "source": "ER-API"}
    except Exception:
        pass

    return None


def main():
    tasks = {
        "jkm": lambda: fetch_yahoo("JKM=F"),
        "cld": fetch_shpgx_cld,
        "henry": lambda: fetch_yahoo("NG=F"),
        "ttf": fetch_ttf,
        "wti": lambda: fetch_yahoo("CL=F"),
        "brent": lambda: fetch_yahoo("BZ=F"),
        "cny": fetch_usdcny,
    }

    result = {"updated_at": datetime.now().strftime("%H:%M")}
    with ThreadPoolExecutor(max_workers=7) as pool:
        futures = {key: pool.submit(fn) for key, fn in tasks.items()}
        for key, fut in futures.items():
            try:
                result[key] = fut.result(timeout=TIMEOUT_SEC + 4)
            except Exception:
                result[key] = None

    sys.stdout.write(json.dumps(result, ensure_ascii=False))
    sys.stdout.flush()


if __name__ == "__main__":
    main()
