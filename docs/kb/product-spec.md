# Product spec

Mac Stats is a macOS menu bar app. It shows live system statistics for six metrics:
CPU, memory, network, GPU, disk I/O and disk usage. Each metric can show its current value,
a chart of a configurable period, or both. The app has no Dock icon (`LSUIElement`).

The clickable wireframe in [wireframe.html](wireframe.html) is the visual reference.
Defaults for everything below are in [configuration.md](configuration.md).

## 1. Items

- An **item** is one metric instance. Kinds: `cpu`, `memory`, `network`, `gpu`, `diskIO`, `diskUsage`.
- `network` and `diskUsage` items can be added more than once. Each copy has a target:
  a network interface (or all interfaces), or a volume.
- Each item has two independent switches:
  - **Menu bar**: the item has a slot in the menu bar.
  - **Menu**: the item appears in the Other metrics list and in the overview.
- An item with Menu bar off and Menu on is **menu only**. It has no slot, but it is one click away in every menu.
- **Remove** deletes an item from the list. **Add item** brings back removed items or adds a copy
  for another interface or volume. A newly added item starts as menu only.
- One shared order controls the menu bar (left to right), the Other metrics list and the overview cards.
  Reorder by dragging a row in Settings, or by focusing a row and pressing ⌥↑ / ⌥↓.

## 2. Menu bar

### 2.1 Display modes (per item)

| Mode | What it shows |
| --- | --- |
| Number | Only the current value. The narrowest option. |
| Chart | A tiny history chart. GPU uses bars, others use a line with a light fill. |
| Chart + number | The tiny chart followed by the value. |
| Gauge | A vertical fill bar plus the value. |
| Two values | Two small stacked lines, such as upload and download. |
| Narrow (label on a bar) | The label's letters stacked top to bottom (`C` `P` `U`) over a bar that fills from the bottom with the current use (the gauge value). About 11 pt wide: the smallest option. |

- Items are as narrow as possible: each status item is exactly as wide as its drawing (no extra padding),
  with 2 pt after the label and 3 pt between other parts. The spacing between items is set by macOS.
- An optional short **label** (for example `CPU`) is drawn before the value.
- The tiny chart covers a configurable window: last 30 s, 1 min or 2 min.
- The tiny chart has no scale numbers (it is only 15 points tall).
- Menu bar charts can be **in color** or **one color, like the menu bar text** (template image).
- The **compact group** mode (several metrics in one item) is a design idea for later. It is not in 0.1.0.

### 2.2 Mac Stats icon

- A generic bars icon that opens all metrics.
- It shows when its switch is on, and **always when no other item is in the menu bar**, so the app never disappears.

### 2.3 Click behavior

- Click an item: opens what **Clicking a menu bar item opens** is set to: the item's own menu, or the overview.
- ⌥-click an item: opens the other one.
- Click the same item again, click outside, or press Esc: closes all panels.
- The Mac Stats icon opens the overview in overview mode. In item-menu mode it opens the **All metrics** list.

### 2.4 Busy items show themselves

An item that is not in the menu bar shows there by itself while it is unusually busy. It is drawn in the
**Narrow** style with a light red background and a **red** bar, so it takes almost no room and stands out. When it calms down, it goes away
again after **Keep it shown after it calms down** (default 1 min). It stays while its menu is open.

Each item learns its **normal** value: a slow moving average (about 10 min; about 30 min while busy, so hours of
steady load slowly become the new normal). "Busy" means one of these, held for **10 s** without a break (short
spikes do not count):

| Item | Busy when |
| --- | --- |
| CPU, GPU | At or above **60%** (setting: 50, 60, 75, 90), or at least **3×** normal (setting: off, 2×, 3×, 5×) and at least 30%. |
| Memory | macOS reports memory pressure (warning or critical), at once. Or the pressure value (used % when macOS gives none) is 15 points or more above normal. Memory use is always high, so "3×" does not apply. |
| Disk I/O | 300 MB/s or more, or at least 3× normal and at least 20 MB/s. |
| Disk usage | 90% full or more, or 2 points fuller than normal (checked every 10 min, no 10 s wait). |
| Network | High network activity (section 12.2). |

- It calms down when the value stays under 80% of every start level (and the outside reason is gone) for the keep
  time.
- A busy item's menu starts with a red-tinted box: **Shown because it is busy** (or **Busy right now** for an item
  that is in the menu bar anyway), since when, one line with the value and the reason (for example
  `CPU 78% · over the 60% limit` or `Disk I/O 240 MB/s · 8× its normal 30 MB/s`), and **Using it most**: the top 3
  of its processes list (CPU, Memory or Disk I/O top processes, GPU or Network top apps; Disk usage uses the disk
  top processes). The list follows section 5.1: stable order, heat colors.
- The menu of an item shown only because it is busy leaves out the Other metrics list, so it stays short.
- Each process has a short **what is this?** line (one line; the full text on hover) from a built-in list of
  common macOS processes and apps. A name
  that is not in the list gets a **Search the web** button instead. It opens a DuckDuckGo search for
  `macOS process "<name>"` in the browser. Mac Stats itself sends nothing. The same description is the tooltip of
  rows in the Top processes breakdowns.
- Settings › Menu › Busy items has the switch and the three settings. Each item also has **When hidden, show it in
  the menu bar while busy** (Items tab; default on).

## 3. Item menu (level 0)

Top to bottom:

1. **Header**: item name and its big current value. A sub line with context
   (for example `10 cores · 6 performance, 4 efficiency`).
2. **Period chips**: `1m 5m 15m 1h 6h 24h 7d 30d`. Changes this item's chart period. Remembered per item.
3. **Chart** of the chosen period (see section 7).
4. **Legend** of the chart's series.
5. **Detail rows**. Rows ending in › open a breakdown panel to the side (section 5).
6. **Other metrics** (if turned on): a header with the count, then one summary row per other item with Menu on.
7. **Footer actions**: Open Activity Monitor · Item settings… (⌘,) · Hide from menu bar (or Show in menu bar for a menu-only item).

### 3.1 Other metrics list

- One row per item: name, then a summary that depends on the item's **Row in Other metrics** setting:
  Value + chart, Value only, or Two values.
- List style: **Compact rows** (one line, small chart) or **Mini charts** (taller rows, larger chart).
- Hover a row (or click it): that item's full menu opens to the side as a **side menu** (level 1).
  The side menu is the same as the item menu from the menu bar, but it leaves out its own Other metrics list.
- The side menu's rows with › open a breakdown panel (level 2).
- Setting **Open a metric's side menu**: On hover (default) or Only on click.

### 3.2 All metrics list (Mac Stats icon, item-menu mode)

- Header `All metrics` with `Hover a metric to open its menu.`
- One summary row per item with Menu on. Side menus as in 3.1.
- Footer: Settings… (⌘,) · Quit Mac Stats (⌘Q).

## 4. Overview (alternative to the item menu)

- Header `All items` and `N items · click one for its menu`.
- One set of period chips shared by all cards (default 15m).
- A grid of **cards**, one per item with Menu on, in the shared order. 1, 2 or 3 columns.
- Each card: name, big value, chevron; then (depending on **Each card shows**) a chart and a details line
  with two key values. Options: Value, chart and details · Value and chart · Value only.
- The card for the clicked menu bar item is outlined.
- Clicking a card **or its chart** opens that item's own menu:
  - **Beside the overview** (default): as a side menu. Click the card again to close it.
  - **In place**: the panel switches to the item menu with a `‹ All items` row at the top to go back.
- Footer: Settings… · Quit Mac Stats.

## 5. Breakdown panels (› rows)

| Item | Rows (› = breakdown) |
| --- | --- |
| CPU | User · System · Idle · Per core › · Top processes › · Load average › · Temperature and clock › (add-on, explains it is not in v1) |
| Memory | App memory · Wired · Compressed · Cached files · Memory pressure › · Top processes › · Swap › |
| Network | Download · Upload · Interfaces › · Top apps › · Totals › · Public IP › (asked when opened; section 5.2) |
| GPU | Device · Renderer · Tiler · Top apps › · GPU memory › |
| Disk I/O | Read · Write · Per disk › · Top processes › · Operations › |
| Disk usage | Used · Available · Purgeable (counted as free) · Volumes › · Largest folders › · Trend › |

Breakdown panel types:

- **List**: icon, name, optional sub line, value, small sparkline. Shows up to **Rows in breakdown panels** (5, 8, 12),
  then `+ N more · change in item settings`. Ranked lists follow section 5.1.
  The value and the sparkline are fixed-width columns: the value first (right-aligned), the sparkline at the right
  edge. So both line up in every row, whatever the value's length (`–` for an idle row, or `↓ 12.3 MB/s`).
  A row without a sparkline keeps the empty space when other rows have one.
- **Bars**: grouped horizontal bars (for example performance and efficiency cores, volumes). Bars over 65% are warning
  color, over 85% critical color.
- **Key-value**: a small chart with scale numbers (when it has history) and key-value lines.
- Optional note at the bottom (for example why data is experimental).

### 5.1 Ranked lists: stable order and heat colors

Applies to every "top" list: CPU, Memory and Disk I/O **Top processes**, Network and GPU **Top apps**,
**Interfaces** and **Per disk**.

- **Stable order.** When the panel opens, rows are sorted by the live value, highest first. After that a row keeps
  its place. Rows never move up or down while you look at them.
- **Free slots** are filled at the end, biggest first.
- **Replacing a row** happens in place, never by moving other rows:
  - a row that has had no traffic or load for **30 s** gives its slot to the biggest outside candidate;
  - an outside candidate that is **1.5×** bigger than a row's peak of the last 30 s takes that row's slot;
  - a row stays at least **5 s**, so two rows cannot swap back and forth.
- A row whose app is gone keeps its slot until it is replaced. It is dimmed and shows `–`.
- **Heat colors.** Each live number is colored from **green** (lowest value in the list right now) through yellow to
  **red** (highest right now). The color follows the live value, not the history. So when values change, you can
  follow the busiest app by its color, not by its position. A value too small to show (it reads `0 KB/s` or
  `0.0%`) gets no color.
- **One size.** The list always has **Rows in breakdown panels** slots (empty slots stay blank), and the
  `+ N more` line is always there. The panel keeps one size while apps come and go.
- Processes with the same name are one row, with the number of processes (`×3`).
- Interfaces and disks: every one gets a slot, even when idle (there are few of them).
- Network → Top apps has a button **Open Network Activity…** (section 12).

### 5.2 Public IP

The only part of Mac Stats that uses the internet.

- **When**: only when the Public IP panel opens, or when you click **Check again**. Never in the background.
  An answer is reused for 5 minutes, unless the local addresses change (a new network).
- **Where**: HTTPS to Cloudflare's `https://1.1.1.1/cdn-cgi/trace`. If that fails, `https://api.ipify.org`.
  The session keeps no cookies and no cache. The user agent is just `MacStats`.
- **Setting** (Settings › Network › Public IP):
  - **Default path only** (default): one request, the way every app goes out (through the VPN when one is on).
  - **Each network path (also outside a VPN)**: also one request through each interface that has an IPv4
    address (Wi-Fi, Ethernet, each VPN tunnel), using Network.framework's required interface. This shows, for
    example, the VPN's exit address and the real address side by side. The request through Wi-Fi or Ethernet goes
    around the VPN, so the service sees the real address. Settings says this in orange. An interface with no way out
    (for example a VPN that blocks other traffic) shows `no way out`.
  - **Off**: no requests; the panel says how to turn it on.
- **Panel**: Local, Public (or Public (default) and one `Via Wi-Fi (en0)` / `Via VPN (utun4)` line per path),
  Checked (time), From (the service that answered). A failed check keeps the last address, marked `(last known)`.
- The menu row shows the address once known, `on request` before, or `off`.
- The address is never logged.

## 6. Panel behavior

- At most **three levels**: menu (0) → side menu or breakdown (1) → breakdown (2).
- Each level opens to the **right**. If it does not fit, it opens to the **left**. Deeper levels keep the parent's
  direction. If neither side fits, the panel overlaps, like a macOS menu.
- The side panel's top aligns with the hovered row.
- **Hover intent**: a row opens its side panel after 60 ms. When a side panel is already open, the delay is 160 ms,
  so a diagonal mouse move into the open panel does not switch rows.
- Moving the pointer into a child panel cancels pending switches in its parents.
- The highlighted row stays highlighted while its side panel is open.
- Panels never take focus away from the active app (non-activating), but they accept keyboard input for Esc.

## 7. Charts

- Chart types: **stacked** (CPU: system + user; memory: wired + app + compressed), **mirror** (network: download up,
  upload down; disk I/O: read up, write down), **area** (GPU device utilization; disk usage used space).
- **Scale numbers** sit **inside the plot** as an overlay (max, middle, zero), with a light outline for contrast.
  They never shrink the chart or move its edges. Overview cards show max and zero only.
- Below the item-menu chart: `−<period>` on the left and `now` on the right.
- Mirror charts label their halves inside the plot: `▲ download` / `▼ upload` (or read / write).
- A chart draws at most 300 points (downsampled with min / average / max buckets).
- **Chart values on hover** (setting): Off (default) · Only while holding ⌥ · Always.
  When shown: a dashed crosshair, a dot per series, and a tooltip with the item name, the time (`14:29:56`,
  `Thu 16:10` or `Tue 24 Nov · 09:00` depending on period), how long ago, each series value and, for stacked charts,
  the total. While values show, that chart stops updating so the value does not slide away.

## 8. Appearance

- **Match system** (default) follows macOS light and dark mode and switches live.
- **Light** or **Dark** forces the app's menus and windows only.
- Menu bar images are redrawn when the menu bar appearance changes.

## 9. Settings window

Tabs: **Items**, **Menu**, **General**, **Network**, **History**. Opened by Item settings…, Settings…, or ⌘, while a panel is open.
It also opens without the menu bar: open the app again while it runs (double-click it in Finder, or open it from
Spotlight or Launchpad), or run `open macstats://settings` (`macstats://settings/<item id>` selects that item).

- **Items**: the list (Mac Stats icon row first, then items in order) with Menu bar and Menu switches, drag to reorder,
  `+ Add item`, `− Remove`. The detail pane for the selected item: preview, Show in menu bar as, Row in Other metrics,
  Label, Value shown, Menu bar chart covers, Menu chart opens at, Sample every, Rows in breakdown panels, Color.
- **Menu**: Clicking a menu bar item opens · Item menu (Under the details: show the other metrics; List style;
  Open a metric's side menu) · Overview (Clicking a card or its chart; Columns; Each card shows; Chart period hint) ·
  Both (which metrics and order hint; Reset to default).
- **General**: Appearance · Chart values on hover · Menu bar charts · Open at login · On battery ·
  When the screen is locked · Units · Configuration Export… / Import….
- **Network**: Find high network activity · More than (MB) · In (seconds) · And compared with normal traffic ·
  Keep tracking after menus close · Open Network Activity….
- **History**: Keep history for · Per-app history · Stored on disk (size and path) · Delete all history
  (also clears the network activity periods).

## 10. Refresh and sampling

- Totals update every second (or the item's **Sample every**: 1, 2 or 5 s).
- On battery, the **On battery** setting applies (default: every 2 s).
- Per-app lists refresh every 2–5 s, and **only while a panel that needs them is open**.
- `nettop` (per-app network) follows section 12.1: while any menu or the Network Activity window is open, for
  2 minutes after the menus close, and during high network activity.
- Disk usage is sampled every 10 minutes (it changes slowly), and when a menu opens.
- When the screen is locked, menu bar drawing pauses (setting). Sampling for history continues.
- Menu-only items are still sampled, so their history is ready when a menu opens.

## 11. Single instance

- Only one Mac Stats runs at a time per user. The running one holds an exclusive lock on
  `~/Library/Application Support/Mac Stats/instance.lock`, so another copy of the app, or the bare binary, counts too.
- A second launch asks the running one to show Settings and quits at once.
- The system releases the lock when the app ends, even after a crash, so a new launch always works.

## 12. Network activity

A separate window, like Activity Monitor but only for network. Open it from:

- the Network item menu: **Network activity…** (footer);
- Network → Top apps: **Open Network Activity…**;
- Settings → Network: **Open…**;
- `open macstats://network`.

### 12.1 Per-app tracking

Per-app rates come from `nettop` (about one sample every 1.3 s). Tracking runs:

1. while any Mac Stats menu is open (it starts the moment a menu opens, so there is history to look at);
2. while the Network Activity window is open (also when it is minimized);
3. during high network activity (section 12.2);
4. for **Keep tracking after menus close** (default 2 min) after the last menu closes.

For each app Mac Stats keeps: live download and upload, total since first seen, peak rate and when, first seen,
**heavy since** (the first time the app alone moved data at the high-activity rate, for example 10 MB / 20 s =
500 KB/s), and the rate history of the last hour (about 3000 points). Apps quiet for 1 h are forgotten.
App history is kept in memory only.

### 12.2 High activity

Mac Stats watches the total rate of all interfaces (no VPN tunnels) all the time. This is cheap: it uses the
totals it already samples.

- **Starts** when both are true:
  - more than **10 MB** moved in the last **20 s** (both settings), and
  - the 20 s average rate is at least **3×** the normal rate (setting; "Don't compare" turns this check off).
- **Normal rate**: a slow moving average of the total rate (about 10 min). During high activity it moves slower
  (about 30 min), so a long download stays one period. Steady traffic for about half an hour becomes the new normal.
  This stops a constant stream, like video, from counting as high activity all the time.
- **Ends** when the 20 s average falls below half of the start level.
- The **start time** is the first sample in the window that rose above the background (1.5× normal, and at least a
  fifth of the high-activity rate). It can be up to 20 s before the moment of detection.
- When it starts, per-app tracking starts too (if it was not already running).

Each period records: start, detection, end, data moved, peak rate and when, and per app: data moved during the
period, peak rate, and **heavy from** (when that app first reached the high-activity rate). The app that reached it
first is shown as **first heavy app**, the likely cause. The last 100 periods are saved in
`~/Library/Application Support/Mac Stats/network-events.json` and survive restarts. A period that was still going
on when the app quit is closed at its last sample.

### 12.3 Window

- Header: Apps / High activity tabs, live total ↓ and ↑, a high-activity banner while one is going on, why tracking
  runs (or that it does not), and the detection rule with the current normal rate.
- **Apps** tab: a table with App, Download, Upload, Total, Peak, Heavy since, First seen.
  - Rows keep their order. Clicking a column header sorts **once**; live updates never move rows. New apps are added
    at the end. **Sort by live usage** sorts once by the current rate. **Clear** forgets all apps.
  - Download and upload numbers use the heat colors of section 5.1 (zero is gray).
  - Below the table: the selected app's download and upload over 5 min, 15 min or 1 h. With nothing selected: all
    traffic, from the Network item's history. Gaps (tracking was off) break the lines.
  - **Pick a period**: drag on the chart along the time axis. The period shows as a shaded band with two edges.
    Drag an edge to move it (the pointer turns into ↔ over an edge). A click without a drag clears the period.
    **Show live** above the table also clears it. Closing the window clears it.
  - While a period is picked, the table shows each app's data **for that period**: Downloaded, Uploaded,
    In period (bytes), Peak (highest rate in the period, and when), Heavy from (first time in the period the app
    reached the high-activity rate). Only apps that moved data in the period are listed, biggest first when the
    period is picked; after that the order stays put like the live table. Heat colors follow the period's bytes.
  - The line above the table shows the period (start – end, length) and the data all apps moved in it. If per-app
    tracking was off for part of the period, it adds "apps measured for N s of it", because app data exists only
    for measured time.
  - App data for a period is the sum of rate × measured time of each nettop round inside the period. It uses the
    same samples as the live table, so it covers at most the last hour.
- **High activity** tab: the periods, newest first (`NOW` badge on an ongoing one), with time, duration, data, peak and
  first heavy app. Selecting one shows its apps (data, peak, heavy from) and all traffic from 1 min before to 1 min
  after. **Clear…** removes all periods except an ongoing one.

