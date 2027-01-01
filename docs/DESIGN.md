---
name: "Selfspace — Waymark Design System"
description: "Calm, privacy-first, token-driven iOS design system for Waymark Option B: full-bleed map canvas, peekable bottom sheet, strict 60-30-10 color architecture, and zero visual clutter."
---

## Overview

Selfspace is an open-source, KISS, privacy-first suite of native iOS apps for self-hosters. The design language is **Apple-Native Elevated**: quiet whitespace, crisp typography, translucent materials, and automatic Light/Dark parity—built with the restraint of an independent studio.

Waymark uses an edge-to-edge full-bleed map canvas paired with an Apple Maps / Find My style peekable rounded bottom sheet. Every surface is semantic-token-driven so users can swap signature color schemes via `.selfspacetheme.json` without altering layout code.

## Colors

Selfspace uses a timeless, cohesive **Prussian Blue & Warm White** 5-color palette across the entire suite:
- **Prussian Blue:** `#0A1128`
- **Deep Navy:** `#001F54`
- **Yale Blue:** `#034078`
- **Cerulean:** `#1282A2`
- **Warm White:** `#FEFCFB`

All screens follow a strict **60-30-10 color architecture** with Light and Dark mode parity:
- **Light Mode:** 60% Warm White (`#FEFCFB`) dominant canvas, 30% soft cool tint (`#EFF3F7` / `#E3EAF2`) sheets and grouped cards with Prussian Blue (`#0A1128`) text and Yale Blue (`#034078`) structure, 10% Cerulean (`#1282A2`) accent.
- **Dark Mode:** 60% Prussian Blue (`#0A1128`) dominant canvas, 30% Deep Navy (`#001F54`) bottom sheet, cards, and controls with Warm White (`#FEFCFB`) text, 10% Cerulean (`#1282A2`) accent.
- **Harmonized Member Pins:** Member avatars and map pins stay strictly within the palette family (`Yale Blue #034078` and `Cerulean #1282A2` with `Warm White #FEFCFB` initials and ring).

## Typography

On native iOS, Selfspace uses Apple's **SF Pro** (`system`) with **SF Mono** (`monospacedDigit`) for battery percentages and telemetry. Custom `.selfspacetheme.json` files can switch font design between `system`, `rounded`, `mono`, and `serif`.

## Do's and Don'ts

- **Strictly no subtitles or taglines under headings:** Screen and sheet titles stand completely alone.
- **Strictly no middle dots (`·`) anywhere:** Separate status and timestamps cleanly using left/right alignment or vertical stacking.
- **Flat, calm hierarchy — no boxes inside boxes:** Keep generous whitespace, avoid nested cards inside list rows, and show only icons that earn their place.
- **Strict 60-30-10 color balance:** 60% calm canvas, 30% secondary sheet/list surfaces, 10% signature accent.
- **Tabular numerals:** Always apply `.monospacedDigit()` to battery percentages and numeric values.

## Custom Theme Files (`.selfspacetheme.json`)

See `themes/selfspace-theme.schema.json` (for VS Code autocomplete/validation) and `themes/default.selfspacetheme.json` (starter template). Import any custom `.selfspacetheme.json` on iOS from **Family → Appearance → Import Theme**.
