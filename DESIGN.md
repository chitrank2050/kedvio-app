---
version: alpha
name: Kedvio
description: A compact macOS workspace with collapsible navigation groups and a raised marker for the open page.
colors:
  bg: "#F4F4F6"
  card: "#FFFFFF"
  primary: "#1C1C21"
  fg-2: "#4B4B53"
  pill: "#F1F1F4"
  accent: "#4F46E5"
  caption: "#63636B"
typography:
  body:
    fontFamily: system-ui
    fontSize: 13px
    fontWeight: 400
  group-label:
    fontFamily: system-ui
    fontSize: 11px
    fontWeight: 500
    letterSpacing: 0.04em
spacing:
  nav-inset: 8px
  rail-inset: 10px
  row-gap: 9px
  row-block: 5px
rounded:
  nav: 7px
  group: 12px
components:
  metadata:
    textColor: "{colors.caption}"
  result-row:
    height: 40px
    padding: "{spacing.row-block}"
    textColor: "{colors.primary}"
  navigation:
    backgroundColor: "{colors.bg}"
    textColor: "{colors.fg-2}"
  focus-indicator:
    backgroundColor: "{colors.accent}"
  nav-selected:
    backgroundColor: "{colors.card}"
    textColor: "{colors.primary}"
    rounded: "{rounded.nav}"
    height: 30px
  nav-hover:
    backgroundColor: "{colors.pill}"
    textColor: "{colors.primary}"
    rounded: "{rounded.nav}"
  list:
    backgroundColor: "{colors.card}"
    textColor: "{colors.primary}"
    rounded: "{rounded.group}"
---

## Overview

Kedvio keeps its activity reports, context tools, and diagnostics in one workspace. Fold a group to shorten the rail. If it contains the open page, its selected row stays visible and labels the current context.

## Colors

Use graphite for the selected label and white for its tile on the light-gray rail. On dark appearance the rail becomes #1A1A1E, the tile #2D2D33, primary ink #EDEDF1, and hover a 5% white wash. Reserve indigo for interactive emphasis such as keyboard focus.

## Typography

Use system text at 13 points for destinations. Group headings use 11-point medium text with 0.44-point tracking. A small disclosure chevron communicates whether the group is expanded.

## Layout

Inset the scrollable navigation 10 points. Top-level destinations are 30 points high with 8-point horizontal padding. Keep the CLI status and Settings reachable below the scrolling navigation. Activity retains its indented child hierarchy when expanded.

Keep a 10-point gap between search and results, including an empty list. For a grouped content row, allow at least 40 points of height with 5-point vertical insets, 11 points leading, 9 trailing, and a 9-point item gap. These content metrics are independent of the denser sidebar.

### Screen families

| Task                               | Screens                              | Reading order and behavior                                                                                                                  |
| ---------------------------------- | ------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------- |
| Inspect a recent event or a server | Activity overview, MCP servers       | Read the name first, then its timestamp or connection state. Keep trailing figures aligned. Reveal a truncated name or detail on hover.     |
| Compare or inspect results         | Map, Pack, Outline, Learn, Artifacts | Place controls above results. Keep row groups inside one outline with full-width dividers. Preserve the original dashed empty placeholders. |
| Check a client integration         | Client settings                      | Align names and trailing controls with adjacent rows. Let long explanations increase row height.                                            |

A compact result row starts at 40 points. Use 5 points of vertical padding and 9 points between items. In tabular groups, inherit horizontal insets from the header so labels and values stay aligned. The 40-point component token describes the minimum. Keep chart plots and dense event tables at their own measured dimensions.

### Context

Use the existing Generate map button as the visual reference for the page action. Pair a leading SF Symbol with a short sentence-case label in the small filled primary style. Keep one such action at the trailing edge of the page summary. Choose, Copy, Cancel and row actions retain their secondary or tertiary roles. A busy action keeps its width.

Use 12-point insets in input cards, 12 points between input rows and 8 points between adjacent fields. Align controls along their bottom edge. Give the workspace path the full first row on Map and Pack, including Choose. Keep short fields close together and leave unused space on the right. Allow fields to shrink or wrap as space narrows.

| Page      | Header action     | Layout and behavior                                                                                                                                                                                                                                                  |
| --------- | ----------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Map       | Generate map      | Left-align Focus at up to 320 pt beside Max tokens at 96 pt, with an 8 pt gap. Size ranked results to the content within bounds. Pair Ranked modules with Digest when space permits and stack them at narrow widths. Keep Digest available with zero ranked modules. |
| Pack      | Preview selection | Group Include, Exclude, Changed since and Max tokens below Workspace. Wrap at narrow widths. Extend the divider above Redact secrets to both card edges while keeping text inset and the switch trailing. Show token budget before included files.                   |
| Outline   | Outline           | Keep File, Choose and the symbol filter together when they fit. With no path, Outline opens the file picker. Cancel leaves the page unchanged. A selection runs Outline. Align line ranges at the trailing edge.                                                     |
| Learn     | Analyze           | Group Workspace, Target and Commits. Keep guideline selections, kept count and target path visible before Add guidelines. Analysis is a preview.                                                                                                                     |
| Artifacts | Reveal in Finder  | Use the small filled folder action when the storage root is available. Keep storage figures above the list, Expand aligned at the end of each row and prune review separate.                                                                                         |

**Empty states.** Preserve the original centered dashed ContextPlaceholder on all five pages, including explanatory text, conditional picker or Open Optimizer action, footnotes and keyboard hints. Keep a completed search with zero matches distinct from the initial state. Use a compact progress row with Cancel while running.

**Review checks.** Compare empty and populated states at 810 and 1140 pt content widths and at the narrowest supported window. Test long paths, one result, many results and a failed request. Confirm the Map fields stay grouped, the Pack divider meets both edges and the header actions match in height and fill. Preserve keyboard focus and readable text in both appearances.

### Workspace hierarchy

Use the breadcrumb for the current destination. The wide sidebar pairs the Kedvio mark with its name. The compact sidebar keeps the mark. Page summaries wrap to fit alongside their actions. Separate page sections by 16 points and keep the command footer on the same opaque ground as the window.

Use 13-point semibold headings in sentence case for cards, Settings sections and groups. Metric labels and event columns use 12-point medium text. Preserve acronym casing from the source. Let numbers carry the strongest emphasis in Overview, Clients, Compression and Context window. Keep Events columns aligned with their values.

Tools, MCP servers, Optimizer and Diagnostics use a shared hierarchy of section, state and action. In Map, Pack, Outline, Learn and Artifacts, place the controls ahead of the result group. Settings rows allow 8 points above and below wrapped details. Menu and setup rows expose shortened details on hover.

## Elevation & Depth

The selected navigation tile takes the shared raised-thumb shadow. Hover uses a flat fill. Moving between destinations moves a single highlight. The existing Reduce Motion preference governs selection animation.

The selected label uses medium weight. In light appearance the tile casts two black shadows, 8% at radius 0.25 and 14% at radius 1 with a 1-point downward offset. In dark appearance use a half-point white top highlight at 8% and a black shadow at 30%, radius 1, offset 1 down. Increase Contrast adds a 2-point selection outline. Keyboard focus adds an independent 2-point indigo ring with a 1-point offset. Allow 3 points of clearance at clipping edges.

## Shapes

Use 7-point corners for navigation tiles and 12-point corners for grouped lists. A failed CLI status adds a crossed mark alongside the status text.

Quiet data labels use #63636B on light surfaces and #9C9CA6 on dark surfaces. Zero measurements and optional setup hints must remain readable.

## Components

Group disclosures are keyboard-operable buttons and announce their state. Folding is local to the current window session. The status line continues to distinguish unavailable, checking, missing, and ready states. Page contents retain Kedvio’s existing controls and commands.

For a choice popover, use a 320-point reference width, a 340-point height cap, 11-point corners and a translucent surface. Fit to available space, scroll longer lists, and use an opaque surface when transparency is reduced. The native menu-bar dashboard sizes independently. A segmented switch uses an 8-point track, 2-point inset and 24-point options with 6-point corners.

**Cross-screen acceptance check.** Scan an Activity name, an MCP connection state, and a Context result at the narrowest supported window width. Each row should preserve its trailing action or figure. Wrapped text can grow vertically. Hover a shortened result name to read it in full. Check keyboard navigation and readable captions in both appearances.

**Navigation acceptance check.** Fold Context while viewing Activity. Press ⌘9 to open Map. Context stays folded and shows Map as its selected row. Expand Context and verify Map remains selected. Pack is also reachable through the destination menu.

## Do's and Don'ts

Keep the current destination reachable inside its folded group. Use the same outer row width for hover and selection. Preserve independent states for keyboard focus, pointer hover, and the current destination.

The document follows the [design-md skill](https://github.com/technicianofthesacred/design-md-skill/tree/813e57e8503282a9c60215fb081f2eaea4b958db/skills/design-md).
