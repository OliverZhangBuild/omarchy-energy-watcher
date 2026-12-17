# Omarchy Energy Watcher

An Omarchy 4.5 / 4.6+ (`omarchy-shell`) status bar widget and dropdown panel for monitoring live global LNG, natural gas, crude oil, and USD/CNY prices. Shows **JKM + Brent** side by side on the bar (`JKM 20.26 · Brent 86.08`) and opens a full market panel on click.

## Monitored Benchmarks

- **LNG & Natural Gas**
  - **LNG JKM** (`USD/MMBtu`) — Yahoo Finance `JKM=F` (`query1` → `query2`)
  - **CLD 中国到岸 (USD)** (`USD/MMBtu`) — Shanghai Petroleum & Natural Gas Exchange (SHPGX) direct JSON API (`list9` → `dataList`, no Playwright required)
  - **CLD 中国到岸 (RMB)** (`元/吨`) — Auto-calculated via `CLD × USD/CNY × cldConversionFactor` (default `51.5`, configurable)
  - **Henry Hub** (`USD/MMBtu`) — Yahoo Finance `NG=F`
  - **Dutch TTF** (`EUR/MWh`) — Yahoo Finance `TTF=F` → OilPriceAPI fallback
- **Crude Oil & FX**
  - **WTI Crude** (`USD/Bbl`) — Yahoo Finance `CL=F`
  - **Brent Crude** (`USD/Bbl`) — Yahoo Finance `BZ=F`
  - **USD / CNY** — Yahoo Finance `CNY=X` → Frankfurter API → ExchangeRate-API fallback

## Dependencies

- Omarchy 4.5 / 4.6+ (`omarchy-shell`)
- `python3` (standard library only — no `pip` packages, no Playwright)

## Install

```sh
omarchy plugin add https://github.com/OliverZhangBuild/omarchy-energy-watcher.git --enable
```

## Usage

- **Left-click** the bar pill (`JKM 20.26 · Brent 86.08`) to open or close the dropdown panel.
- **Middle-click** the bar pill (or click `↻` in the panel header) to refresh quotes immediately.
- Press **Escape** to close the panel.

## Configure

```sh
# Adjust CLD USD/MMBtu -> RMB/ton conversion factor (default: 51.5)
omarchy bar set io.github.oliverzhangbuild.energy-watcher cldConversionFactor '"52.0"' --json

# Switch to compact bar label ('J 20.3 · B 86.1')
omarchy bar set io.github.oliverzhangbuild.energy-watcher compactBar true --json

# Change background polling interval (minutes)
omarchy bar set io.github.oliverzhangbuild.energy-watcher refreshIntervalMin 10 --json

# Move to another bar section
omarchy bar move io.github.oliverzhangbuild.energy-watcher --section centerEnd
```

## Validate Locally

```sh
PLUGIN_DIR="$HOME/.config/omarchy/plugins/io.github.oliverzhangbuild.energy-watcher"
omarchy plugin validate "$PLUGIN_DIR"
qmllint -I "$OMARCHY_PATH/shell" "$PLUGIN_DIR/BarWidget.qml" "$PLUGIN_DIR/Panel.qml"
node "$PLUGIN_DIR/tests/model.test.js"
```

## Remove

```sh
omarchy plugin remove io.github.oliverzhangbuild.energy-watcher
```

## License

MIT
