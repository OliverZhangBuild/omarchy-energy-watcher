# Omarchy Energy Watcher

An Omarchy 4.5 / 4.6+ (`omarchy-shell`) status bar widget and dropdown panel for monitoring live global LNG, natural gas, crude oil, and USD/CNY prices. Ported from [`noctalia-jkm-watcher`](https://github.com/OliverZhangBuild/noctalia-jkm-watcher) with zero-dependency concurrent data fetching and multi-source failovers.

## Monitored Benchmarks

- **LNG & Natural Gas**
  - **LNG JKM** (`USD/MMBtu`) — Yahoo Finance `JKM=F` (`query1` → `query2`)
  - **CLD 中国到岸 (USD)** (`USD/MMBtu`) — Shanghai Petroleum & Natural Gas Exchange (SHPGX) direct JSON API (`list9` → `dataList`, no Playwright required)
  - **CLD 中国到岸 (RMB)** (`元/吨`) — Auto-calculated via `CLD × USD/CNY × 51.5`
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

If you prefer to inspect the files before enabling:

```sh
omarchy plugin add https://github.com/OliverZhangBuild/omarchy-energy-watcher.git
omarchy plugin enable io.github.oliverzhangbuild.energy-watcher
```

## Usage

- **Left-click** the bar pill (`LNG: 20.255 USD/MMBtu`) to open or close the dropdown panel.
- **Middle-click** the bar pill (or click `↻` in the panel header) to refresh quotes immediately.
- Press **Escape** to close the panel.
- Trigger from CLI or keybindings:
  ```sh
  omarchy-shell shell summon io.github.oliverzhangbuild.energy-watcher '{}'
  ```

## Configure

Move the widget to another bar section:

```sh
omarchy bar move io.github.oliverzhangbuild.energy-watcher --section centerEnd
```

Switch to compact bar text (`LNG 20.26`) or change the polling interval (minutes):

```sh
omarchy bar set io.github.oliverzhangbuild.energy-watcher compactBar true --json
omarchy bar set io.github.oliverzhangbuild.energy-watcher refreshIntervalMin 10 --json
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
