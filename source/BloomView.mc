import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.ActivityMonitor;
import Toybox.Activity;
import Toybox.Application;
import Toybox.SensorHistory;
import Toybox.Position;
import Toybox.Math;
import Toybox.Weather;

//
// Bloom - a fresh spring meadow watch face.
//
//   - Center:  large digital time (Rounded) + elegant date line (Segoe UI)
//   - Left:    configurable complication (default heart rate)
//   - Right:   configurable complication (default device battery)
//   - Bottom:  steps progress bar, styled as a fresh meadow-green bar
//   - Background: living spring sky gradient, arcing sun/moon, drifting clouds,
//                 rolling green hills, a wildflower meadow, a grove of blossoming
//                 trees that rustle in the breeze, and petals drifting + a bee
//                 orbiting as the seconds marker
//   - Critters:  every so often a little visitor crosses the screen - rabbits hop,
//                songbirds and a butterfly flit across by day; a hedgehog snuffles,
//                a fox slinks, and an owl glides by night. Only ever one at a time,
//                so the meadow stays calm.
//
// The two bottom complications are chosen in the app settings (heart rate, Body
// Battery, device battery, steps, or calories) and each draws a matching icon.
// The sun, day/night, and sky track the REAL sunrise/sunset computed from the
// watch's location and today's date, falling back to a fixed spring schedule when
// no location fix is available. The bee seconds marker is drawn last (on top of
// everything) with a black outline so it stays legible.
//
// Everything scales cleanly relative to the screen dimensions (dc.getWidth()/getHeight()).
//
class BloomView extends WatchUi.WatchFace {

    // --- Screen geometry (resolved in onLayout) ---
    private var mWidth as Number = 0;
    private var mHeight as Number = 0;
    private var mCenterX as Number = 0;
    private var mCenterY as Number = 0;

    // --- State ---
    private var mIsSleep as Boolean = false;
    private var mLowPower as Boolean = false;  // true only on AMOLED in Always-On (burn-in) mode
    private var mFlatGlobes as Boolean = false; // true on MIP: flat 2-tone fills (no banded gradient)
    private var mLastMin as Number = -1;       // throttles low-power partial updates

    // --- Per-frame caches (read once at the top of a redraw, reused by helpers) ---
    private var mSettings as System.DeviceSettings or Null = null;
    private var mClock as System.ClockTime or Null = null;
    private var mActInfo as ActivityMonitor.Info or Null = null;

    // --- Adaptive render quality (self-tunes to the device; #13) ---
    private var mQuality as Number = 2;        // 3 = full detail, 0 = leanest
    private var mFrameStart as Number = 0;
    private const Q_SLOW_MS = 220;             // frame slower than this -> drop a level
    private const Q_FAST_MS = 120;             // frame faster than this -> raise a level

    // --- AMOLED sky-gradient buffer (rendered once, blitted each frame; #9/#12) ---
    private var mSkyBufRef as Graphics.BufferedBitmapReference or Null = null;
    private var mSkyKeyTop as Number = -1;
    private var mSkyKeyBottom as Number = -1;
    private var mSkyKeyW as Number = -1;
    private var mSkyKeyH as Number = -1;

    // --- Reusable hill polygon buffer (avoids per-frame allocation; #3) ---
    private var mHillPts as Array or Null = null;

    // --- Complication option ids (must match resources/settings list values) ---
    private const COMP_OFF      = 0;
    private const COMP_HR       = 1;  // heart rate (BPM)
    private const COMP_BODY     = 2;  // Body Battery (%)
    private const COMP_BATTERY  = 3;  // device battery (%)
    private const COMP_STEPS    = 4;  // step count
    private const COMP_CALORIES = 5;  // calories (kcal)

    // --- Critter ids (the little visitors that cross the screen) ---
    private const CR_RABBIT    = 0;  // day, ground
    private const CR_BIRD      = 1;  // day, sky (a little flock)
    private const CR_BUTTERFLY = 2;  // day, sky
    private const CR_HEDGEHOG  = 3;  // night, ground
    private const CR_FOX       = 4;  // night, ground
    private const CR_BAT       = 5;  // night, sky (birds don't fly at night)
    private const CR_OWL       = 6;  // night, sky

    // --- Settings (see resources/settings) ---
    private var mShowDate as Boolean = true;
    private var mStepGoalOverride as Number = 0;  // 0 => use device step goal
    private var mLeftComp as Number = COMP_HR;       // bottom-left complication
    private var mRightComp as Number = COMP_BATTERY; // bottom-right complication
    private var mShowCritters as Boolean = true;     // the crossing visitors

    // --- Heart-rate cache (sensor read throttled to once every ~10s) ---
    private var mCachedHr as Number or Null = null;
    private var mHrLastSec as Number = -100;

    // --- Sunrise/sunset cache (recomputed when the day or first fix changes) ---
    private var mSunDay as Number = -1;        // day-of-year the times were computed for
    private var mSunValid as Boolean = false;  // true once a real location fix was used
    private var mSunrise as Float = 6.5;       // local hours; defaults = fixed spring schedule
    private var mSunset as Float = 18.5;
    private var mSunLastTry as Number = -10000; // epoch sec of the last retry while not-yet-valid (#7)

    // --- Fonts (vector fonts with safe fallbacks) ---
    private var mFontTime as Graphics.FontType or Null = null;
    private var mFontDate as Graphics.FontType or Null = null;
    private var mFontValue as Graphics.FontType or Null = null;
    private var mFontLabel as Graphics.FontType or Null = null;

    // --- Color Palettes ----------------------------------------------------
    // Body Battery = fresh spring green
    private const C_BODY_BRIGHT = 0x7BC86C;
    private const C_BODY_DARK   = 0x153A12;
    private const C_BODY_RIM    = 0xAEE490;
    private const C_BODY_GLOW   = 0x2E5A22;

    // Device battery = clear sky blue
    private const C_BATT_BRIGHT = 0x5AB6E6;
    private const C_BATT_DARK   = 0x0E2A3A;
    private const C_BATT_RIM    = 0x9BD8F2;
    private const C_BATT_GLOW   = 0x1E4A6A;

    // Steps bar = meadow green / blossom
    private const C_XP_TRACK    = 0x16301A;
    private const C_XP_FILL     = 0x6FB85A;
    private const C_XP_BRIGHT   = 0xBFE89A;
    private const C_XP_GLOW     = 0x2E5A22;
    private const C_XP_BORDER   = 0xEAFFD6;

    private const BG_COLOR = 0x000000;        // pitch black for AMOLED contrast/battery

    // Star field (positions on the 454 grid, scaled per device). Hoisted out of
    // the per-frame path so the night sky doesn't rebuild two arrays each frame (#3).
    private const STAR_X = [70, 120, 180, 240, 310, 380, 90, 150, 220, 290, 360, 130, 200, 270, 340, 110, 250, 330] as Array<Number>;
    private const STAR_Y = [50, 70, 45, 60, 55, 75, 110, 95, 120, 105, 115, 160, 150, 175, 155, 200, 210, 195] as Array<Number>;

    // Sky-gradient keyframe colors (constant; only the keyframe HOURS vary per day).
    private const SKY_TOP    = [0x0A0E20, 0x1C1E3A, 0x7A5A8A, 0x6AA8D8, 0x4FA0E0, 0x8AB4D4, 0xC56A8A, 0x2A2048, 0x0A0E20] as Array<Number>;
    private const SKY_BOTTOM = [0x12162A, 0x3A2E50, 0xFFB0A0, 0xCFE6F0, 0xC2E4F4, 0xEAD8E2, 0xFFC06A, 0x4A3060, 0x12162A] as Array<Number>;
    private const SKY_HOURS_FALLBACK = [0.0, 5.0, 6.5, 9.0, 14.0, 17.0, 18.5, 20.5, 24.0] as Array<Float>;

    function initialize() {
        WatchFace.initialize();
        loadSettings();
    }

    // Read user settings; safe to call any time.
    function loadSettings() as Void {
        try {
            if (Application has :Properties) {
                var showDate = Application.Properties.getValue("ShowDate");
                var stepGoal = Application.Properties.getValue("StepGoalOverride");
                var leftComp = Application.Properties.getValue("LeftComplication");
                var rightComp = Application.Properties.getValue("RightComplication");
                var critters = Application.Properties.getValue("ShowCritters");
                if (showDate != null) { mShowDate = showDate; }
                if (stepGoal != null) { mStepGoalOverride = stepGoal; }
                if (leftComp != null) { mLeftComp = leftComp; }
                if (rightComp != null) { mRightComp = rightComp; }
                if (critters != null) { mShowCritters = critters; }
            }
        } catch (e) {
            // keep defaults
        }
        if (mStepGoalOverride < 0) { mStepGoalOverride = 0; }
    }

    function onLayout(dc as Dc) as Void {
        mWidth = dc.getWidth();
        mHeight = dc.getHeight();
        mCenterX = mWidth / 2;
        mCenterY = mHeight / 2;
        initFonts();
    }

    // Custom fonts generated by gen_fonts.py are loaded here.
    function initFonts() as Void {
        try {
            mFontTime  = WatchUi.loadResource(Rez.Fonts.ExocetTime) as Graphics.FontType;
            mFontValue = WatchUi.loadResource(Rez.Fonts.ExocetValue) as Graphics.FontType;
            mFontLabel = WatchUi.loadResource(Rez.Fonts.ExocetLabel) as Graphics.FontType;
            mFontDate  = mFontLabel;
        } catch (e) {
            mFontTime = null;
            mFontValue = null;
            mFontLabel = null;
            mFontDate = null;
        }

        // Vector-font fallback for anything that didn't load.
        if (Graphics has :getVectorFont) {
            var bold = ["RobotoCondensedBold", "RobotoRegular", "sans-serif"] as Array<String>;
            if (mFontTime == null)  { mFontTime  = Graphics.getVectorFont({ :face => bold, :size => (mWidth * 0.21).toNumber() }); }
            if (mFontDate == null)  { mFontDate  = Graphics.getVectorFont({ :face => bold, :size => (mWidth * 0.058).toNumber() }); }
            if (mFontValue == null) { mFontValue = Graphics.getVectorFont({ :face => bold, :size => (mWidth * 0.085).toNumber() }); }
            if (mFontLabel == null) { mFontLabel = Graphics.getVectorFont({ :face => bold, :size => (mWidth * 0.044).toNumber() }); }
        }

        // Built-in last resort.
        if (mFontTime == null)  { mFontTime  = Graphics.FONT_NUMBER_THAI_HOT; }
        if (mFontDate == null)  { mFontDate  = Graphics.FONT_TINY; }
        if (mFontValue == null) { mFontValue = Graphics.FONT_MEDIUM; }
        if (mFontLabel == null) { mFontLabel = Graphics.FONT_XTINY; }
    }

    function onShow() as Void {
        loadSettings();
    }

    // Single render entry point for both active and low-power frames.
    function onUpdate(dc as Dc) as Void {
        mFrameStart = System.getTimer();   // #13: time this frame to self-tune quality

        var w = mWidth;
        var h = mHeight;

        // Cache the per-frame syscalls once; helpers read these instead of
        // re-querying the system several times per redraw (#6/#10).
        var settings = System.getDeviceSettings();
        mSettings = settings;
        var clockTime = System.getClockTime();
        mClock = clockTime;
        mActInfo = ActivityMonitor.getInfo();

        var hasBurnIn = (settings has :requiresBurnInProtection) && settings.requiresBurnInProtection;
        var burnIn = hasBurnIn && mIsSleep;
        mLowPower = burnIn;
        mFlatGlobes = !hasBurnIn;

        var dx = 0;
        var dy = 0;
        if (burnIn) {
            var shift = computeBurnInShift();
            dx = shift[0]; dy = shift[1];
        }

        var cx = mCenterX + dx;
        var cy = mCenterY + dy;

        // 1. Clear to pitch black
        dc.setColor(BG_COLOR, BG_COLOR);
        dc.clear();

        // Time values
        var hour = clockTime.hour;
        var min = clockTime.min;
        var secVal = clockTime.sec;

        if (!mLowPower) {
            // --- ACTIVE VISUAL LAYER ---

            // A. Resolve today's sunrise/sunset (cached), then get the living
            //    spring-sky gradient colors for the current time.
            updateSunTimes();
            var tNow = hour.toFloat() + min.toFloat() / 60.0;
            var skyColors = getSkyColors(hour, min);
            var cTop = skyColors[0];
            var cBottom = skyColors[1];

            // B. Draw Sky
            var skyH = (h * 0.78).toNumber();
            if (mFlatGlobes) {
                // MIP: Solid fill to prevent ugly banding
                dc.setColor(cTop, cTop);
                dc.fillRectangle(0, 0, w, skyH);
            } else {
                // AMOLED: smooth gradient, cached in a buffered bitmap so the
                // ~per-row fill loop only re-runs when the colors change (#9/#12).
                var skyBmp = getSkyBitmap(w, skyH, cTop, cBottom);
                if (skyBmp != null) {
                    dc.drawBitmap(0, 0, skyBmp);
                } else {
                    // Fallback (no buffered-bitmap support / low memory): direct.
                    var step = 4;
                    for (var y = 0; y < skyH; y += step) {
                        var frac = y.toFloat() / skyH.toFloat();
                        var c = lerpColor(cTop, cBottom, frac);
                        dc.setColor(c, Graphics.COLOR_TRANSPARENT);
                        dc.fillRectangle(0, y, w, step);
                    }
                }
            }

            var isNight = !(tNow >= mSunrise && tNow < mSunset);

            // C. Draw Stars at night
            if (isNight) {
                dc.setColor(0xFFFFFF, Graphics.COLOR_TRANSPARENT);
                for (var i = 0; i < STAR_X.size(); i++) {
                    var stx = (STAR_X[i] * w / 454).toNumber();
                    var sty = (STAR_Y[i] * h / 454).toNumber();
                    dc.drawPoint(stx, sty);
                }
            }

            // D. Draw Arcing Sun / Moon along the real day arc
            var dayStart = mSunrise;
            var dayEnd = mSunset;
            var t = tNow;
            var isDay = !isNight;
            var arcR = (w * 0.38).toNumber();
            var arcCenterY = (h * 0.70).toNumber();

            var angle = 0.0;
            if (isDay) {
                angle = Math.PI - (Math.PI * (t - dayStart) / (dayEnd - dayStart));
            } else {
                var tNight = (t < dayStart) ? (t + (24.0 - dayEnd)) : (t - dayEnd);
                angle = Math.PI - (Math.PI * tNight / (24.0 - (dayEnd - dayStart)));
            }
            var sx = cx + (arcR * Math.cos(angle)).toNumber();
            var sy = arcCenterY - (arcR * Math.sin(angle)).toNumber();

            if (isDay) {
                var sunR = (w * 0.065).toNumber();
                var sunSkyFrac = sy.toFloat() / skyH.toFloat();
                if (sunSkyFrac < 0.0) { sunSkyFrac = 0.0; }
                if (sunSkyFrac > 1.0) { sunSkyFrac = 1.0; }
                var sunSkyColor = lerpColor(cTop, cBottom, sunSkyFrac);

                // Rotating rays - dropped on slower hardware (q0/q1) by #13.
                if (mQuality >= 2) {
                    dc.setColor(0xFFE27A, Graphics.COLOR_TRANSPARENT);
                    dc.setPenWidth(1);
                    var numRays = 8;
                    var secOffset = secVal.toFloat() * 0.02;
                    for (var i = 0; i < numRays; i++) {
                        var rayAngle = (i * (2.0 * Math.PI / numRays)) + secOffset;
                        var rx1 = (sx + (sunR + 2) * Math.cos(rayAngle)).toNumber();
                        var ry1 = (sy + (sunR + 2) * Math.sin(rayAngle)).toNumber();
                        var rx2 = (sx + (sunR + 8) * Math.cos(rayAngle)).toNumber();
                        var ry2 = (sy + (sunR + 8) * Math.sin(rayAngle)).toNumber();
                        dc.drawLine(rx1, ry1, rx2, ry2);
                    }
                }

                // Procedural bloom (warm spring sun)
                dc.setColor(lerpColor(sunSkyColor, 0xFFE07A, 0.25), Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(sx, sy, sunR + 6);
                dc.setColor(lerpColor(sunSkyColor, 0xFFE89A, 0.55), Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(sx, sy, sunR + 3);

                // Core
                dc.setColor(0xFFE27A, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(sx, sy, sunR);
                dc.setColor(0xFFF6CC, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(sx, sy, sunR - 4);
            } else {
                var moonR = (w * 0.055).toNumber();
                var moonSkyFrac = sy.toFloat() / skyH.toFloat();
                if (moonSkyFrac < 0.0) { moonSkyFrac = 0.0; }
                if (moonSkyFrac > 1.0) { moonSkyFrac = 1.0; }
                var moonSkyColor = lerpColor(cTop, cBottom, moonSkyFrac);

                // Pale spring moon base circle
                dc.setColor(0xF0EEDC, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(sx, sy, moonR);
                // Offset circle of sky color to mask crescent
                dc.setColor(moonSkyColor, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(sx + 5, sy - 2, moonR);
            }

            // E. Draw Drifting Clouds (soft white spring clouds)
            var cloudOffset = (min * 60 + secVal).toFloat();
            // Positive modulo so a drifting position that goes negative still wraps
            // back on-screen (Monkey C's % keeps the dividend's sign; #5).
            var span = w + 80;
            var cx1 = (((((w * 0.1 + (cloudOffset * 0.08)).toNumber()) % span) + span) % span) - 40;
            var cx2 = (((((w * 0.7 - (cloudOffset * 0.05)).toNumber()) % span) + span) % span) - 40;
            drawCloud(dc, cx1, (h * 0.18).toNumber());
            drawCloud(dc, cx2, (h * 0.26).toNumber());

            // Resolve which little visitor (if any) is crossing right now, so a
            // sky critter can be drawn behind the hills/trees and a ground one in
            // front of them.
            var crit = mShowCritters ? computeCritter(hour, min, secVal, isNight) : null;

            // F. Sky critters (bird / butterfly / owl) pass behind the hills.
            if (crit != null && isSkyCritter(crit[0])) {
                drawCritter(dc, crit, true);
            }

            // G. Draw Rolling Spring Hills (sine-wave polygons)
            var hillPhase1 = secVal.toFloat() * 0.015;
            var hillPhase2 = secVal.toFloat() * 0.010 + 1.7;
            // Back hill (soft green)
            drawHill(dc, (h * 0.74).toNumber(), 9, 70.0, hillPhase1, 0x5E8A3A);
            // Front hill (deep meadow green)
            drawHill(dc, (h * 0.80).toNumber(), 7, 52.0, hillPhase2, 0x3E6B26);

            // H. Draw Wildflower Meadow Floor
            var floorY = (h * 0.88).toNumber();
            dc.setColor(0x4A7A2C, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(0, floorY, w, h - floorY);
            // A few scattered wildflowers in the grass
            drawWildflowers(dc, floorY);

            // I. Draw a small grove of blossoming trees that rustle in the breeze,
            //    with petals drifting out of each canopy.
            drawGrove(dc, floorY, min, secVal);

            // J. Ground critters (rabbit / hedgehog / fox) walk in front of the grove.
            if (crit != null && !isSkyCritter(crit[0])) {
                drawCritter(dc, crit, false);
            }

            // (The bee seconds marker is drawn LAST, on top of everything.)
        }

        // --- Center Clock & Date ---
        drawTime(dc, cx, cy - (h * 0.05).toNumber());
        if (mShowDate) {
            drawDate(dc, cx, cy + (h * 0.06).toNumber());
        }

        // --- Bottom Complications (Symmetrical Layout) ---
        var metricsY = (h * 0.815).toNumber() + dy;
        var leftX    = (w * 0.22).toNumber() + dx;
        var rightX   = (w * 0.78).toNumber() + dx;

        // Bottom complications are user-configurable (see resources/settings).
        drawComplication(dc, leftX, metricsY, mLeftComp);
        drawComplication(dc, rightX, metricsY, mRightComp);

        // Steps Progress Bar & Numeric Text (Centered)
        var barW = (w * 0.38).toNumber();
        var barH = 8;
        var barY = (h * 0.91).toNumber() + dy;
        var stepsFraction = getStepFraction();
        drawXpBar(dc, cx, barY, barW, barH, stepsFraction);

        if (!burnIn) {
            var actInfo = (mActInfo != null) ? mActInfo : ActivityMonitor.getInfo();
            var steps = (actInfo != null && actInfo.steps != null) ? actInfo.steps : 0;
            var stepsStr = steps.format("%d") + " STEPS";
            drawTextWithOutline(dc, cx, barY - 14, mFontLabel, stepsStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER, 0xFFFFFF);
        }

        // --- Bee Seconds (drawn LAST so it sits above everything) ---
        // A black-outlined bumblebee orbits the dial as the seconds marker. Gated
        // on mIsSleep (not mLowPower) so it hides cleanly in low power on EVERY
        // device class - mLowPower is never true on MIP, so a !mLowPower gate would
        // leave the marker parked/frozen there in low power (#14).
        if (!mIsSleep) {
            var secAngle = (secVal * 6.0) * Math.PI / 180.0;
            var secRadius = (mWidth * 0.44).toNumber() - 10;
            var bsx = cx + (secRadius * Math.sin(secAngle)).toNumber();
            var bsy = cy - (secRadius * Math.cos(secAngle)).toNumber();
            drawBee(dc, bsx, bsy, (mWidth * 0.024).toNumber(), secVal);
        }

        // #13: nudge render quality from how long this active frame took, with
        // hysteresis. Don't adapt on the dim AOD layer (it draws almost nothing).
        if (!mLowPower) {
            var dt = System.getTimer() - mFrameStart;
            if (dt > Q_SLOW_MS) {
                if (mQuality > 0) { mQuality--; }
            } else if (dt < Q_FAST_MS) {
                if (mQuality < 3) { mQuality++; }
            }
        }
    }

    // Anti-burn-in pixel shift for AMOLED always-on, keyed on the minute. Shared
    // by onUpdate and onPartialUpdate so both layers shift identically (#2).
    private function computeBurnInShift() as Array<Number> {
        var clock = (mClock != null) ? mClock : System.getClockTime();
        var phase = clock.min % 4;
        if (phase == 1)      { return [4, 2] as Array<Number>; }
        else if (phase == 2) { return [-3, 4] as Array<Number>; }
        else if (phase == 3) { return [3, -4] as Array<Number>; }
        return [0, 0] as Array<Number>;
    }

    // ------------------------------------------------------------------ Elements

    function drawTime(dc as Dc, cx as Number, cy as Number) as Void {
        var clock = (mClock != null) ? mClock : System.getClockTime();
        var hour = clock.hour;
        var min = clock.min;
        var settings = (mSettings != null) ? mSettings : System.getDeviceSettings();
        var is24 = settings.is24Hour;
        if (!is24) {
            hour = hour % 12;
            if (hour == 0) { hour = 12; }
        }
        var hourStr = is24 ? hour.format("%02d") : hour.format("%d");
        var timeStr = hourStr + ":" + min.format("%02d");

        // Dim in AOD, soft white otherwise
        var color = mLowPower ? 0x6E6E6E : 0xFFFEFA;
        drawTextWithOutline(dc, cx, cy, mFontTime, timeStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER, color);
    }

    // English weekday/month abbreviations, indexed by the numeric values that
    // FORMAT_SHORT returns (day_of_week: 1=Sunday..7=Saturday; month: 1..12).
    // We build the date line from these instead of the device's *localized*
    // day_of_week/month strings (FORMAT_MEDIUM): the custom Exocet label font is
    // Latin-only, so on a non-Latin locale (e.g. Chinese) those localized names
    // have no glyphs and render as garbled boxes (#venu4-cjk).
    private const DOW_ABBR = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"] as Array<String>;
    private const MON_ABBR = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"] as Array<String>;

    function drawDate(dc as Dc, cx as Number, y as Number) as Void {
        var info = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var dow = info.day_of_week;
        var mon = info.month;
        var dowStr = (dow != null && dow >= 1 && dow <= 7) ? DOW_ABBR[dow - 1] : "";
        var monStr = (mon != null && mon >= 1 && mon <= 12) ? MON_ABBR[mon - 1] : "";
        var dateStr = dowStr + "   " + monStr + " " + info.day;

        // Append weather if available. Skipped in always-on so the weather lookup
        // stays out of the partial-update budget, and the dim AOD date stays
        // identical between the full and partial redraws - no flicker (#11).
        var weatherStr = mLowPower ? null : getWeatherString();
        if (weatherStr != null) {
            dateStr = dateStr + "   •   " + weatherStr;
        }

        // Dim in AOD, blossom pink otherwise
        var color = mLowPower ? 0x555555 : 0xFFB4CE;
        drawTextWithOutline(dc, cx, y, mFontDate, dateStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER, color);
    }

    private function drawCloud(dc as Dc, x as Number, y as Number) as Void {
        dc.setColor(0xF2F4F8, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x - 12, y, 10);
        dc.fillCircle(x + 12, y, 10);
        dc.fillCircle(x, y - 5, 14);
        dc.fillRectangle(x - 12, y - 2, 24, 12);
    }

    // Rolling spring hill - a sine-wave polygon filled to the bottom of the screen.
    private function drawHill(dc as Dc, yBase as Number, amp as Number, waveLen as Float, phase as Float, color as Number) as Void {
        var w = mWidth;
        var h = mHeight;

        var steps = 12;
        var stepW = w / steps;

        // Reuse a persistent point buffer instead of allocating one (plus 15 pair
        // literals) per hill, per frame. Mutate the [x,y] pairs in place (#3).
        if (mHillPts == null) {
            var buf = new [steps + 3] as Array<Array>;
            for (var k = 0; k < steps + 3; k++) { buf[k] = [0, 0]; }
            mHillPts = buf;
        }
        var points = mHillPts;
        points[0][0] = w; points[0][1] = h;
        points[1][0] = 0; points[1][1] = h;

        for (var i = 0; i <= steps; i++) {
            var x = i * stepW;
            var angle = (x.toFloat() / waveLen) + phase;
            var y = yBase + (amp * Math.sin(angle)).toNumber();
            points[i + 2][0] = x;
            points[i + 2][1] = y;
        }

        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(points);
    }

    // A scattering of little wildflowers across the meadow floor.
    private function drawWildflowers(dc as Dc, floorY as Number) as Void {
        var w = mWidth;
        var h = mHeight;
        var fx = [50, 130, 210, 300, 360, 410] as Array<Number>;
        var fyf = [0.45, 0.7, 0.5, 0.72, 0.5, 0.68] as Array<Float>;
        var petalColors = [0xFFC0D8, 0xFFF2A0, 0xFFFFFF, 0xE6A8E0, 0xFFC0D8, 0xFFF2A0] as Array<Number>;
        for (var i = 0; i < fx.size(); i++) {
            var x = (fx[i] * w / 454).toNumber();
            var y = floorY + ((h - floorY) * fyf[i]).toNumber();
            drawFlower(dc, x, y, (w * 0.012).toNumber() + 2, petalColors[i % petalColors.size()]);
        }
    }

    // A simple five-petal wildflower with a golden center.
    private function drawFlower(dc as Dc, x as Number, y as Number, r as Number, color as Number) as Void {
        if (r < 3) { r = 3; }
        // short green stem
        dc.setColor(0x2E5A1E, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        dc.drawLine(x, y, x, y + r + 2);
        // petals
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var pr = (r * 0.5).toNumber();
        if (pr < 2) { pr = 2; }
        for (var i = 0; i < 5; i++) {
            var a = i * (2.0 * Math.PI / 5.0) - Math.PI / 2.0;
            var px = x + (r * 0.6 * Math.cos(a)).toNumber();
            var py = y + (r * 0.6 * Math.sin(a)).toNumber();
            dc.fillCircle(px, py, pr);
        }
        // golden center
        dc.setColor(0xFFD24A, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y, pr);
    }

    // A small grove of blossoming trees. Each tree rustles a little in the breeze,
    // and a handful of petals spill out of its canopy and flutter down to the
    // meadow - petals only ever originate from a tree, never from empty sky.
    private function drawGrove(dc as Dc, floorY as Number, min as Number, secVal as Number) as Void {
        var w = mWidth;
        var tSec = (min * 60 + secVal).toFloat();

        // Tree layout: base X (fraction of width) + canopy scale. Two large trees
        // frame the edges; two smaller ones sit further back toward the center.
        var txf = [0.86, 0.10, 0.72, 0.27] as Array<Float>;
        var tsc = [1.00, 0.92, 0.60, 0.64] as Array<Float>;

        // Draw the trunks + canopies first.
        for (var i = 0; i < txf.size(); i++) {
            var sway = 0.05 * Math.sin(tSec * 0.04 + i * 1.3);
            drawBlossomTree(dc, (txf[i] * w).toNumber(), floorY, sway, tsc[i]);
        }

        // Then drift petals down out of each canopy (drawn on top of the trees).
        var colors = [0xFFC0D8, 0xFFF2F6, 0xF8B0CE, 0xFFD6E4, 0xF6C0DC] as Array<Number>;
        // Drifting petals scale with adaptive quality (#13): 3 / 3 / 2 / 1 per tree.
        var petalsPerTree = (mQuality >= 2) ? 3 : ((mQuality == 1) ? 2 : 1);
        for (var i = 0; i < txf.size(); i++) {
            var scale = tsc[i];
            var sway = 0.05 * Math.sin(tSec * 0.04 + i * 1.3);
            var canopyX = canopyCenterX((txf[i] * w).toNumber(), sway, scale);
            var canopyY = canopyCenterY(floorY, scale);
            var canopyR = (0.14 * w * scale);

            for (var k = 0; k < petalsPerTree; k++) {
                var seed = i * 7 + k;
                var speed = 0.0006 + (k % 3) * 0.00025;
                var fall = (tSec * speed + seed * 0.37);
                fall = fall - Math.floor(fall);

                var startY = canopyY - (canopyR * 0.4).toNumber();
                var endY = floorY + 6;
                var y = (startY + fall * (endY - startY)).toNumber();

                // Spread petals across the canopy width, then let them drift
                // sideways more and more as they fall.
                var spread = ((k - (petalsPerTree - 1) / 2.0)) * canopyR * 0.6;
                var drift = canopyR * 0.5 * Math.sin(tSec * 0.06 + seed);
                var x = (canopyX + spread + drift * fall).toNumber();

                drawPetal(dc, x, y, (w * 0.012 * scale).toNumber() + 2, colors[seed % colors.size()], false);
            }
        }
    }

    // Canopy center, kept in sync between tree drawing and petal spawning.
    private function canopyCenterX(baseX as Number, sway as Float, scale as Float) as Number {
        return (baseX - mWidth * 0.03 * scale + sway * 40 * scale + sway * 20).toNumber();
    }

    private function canopyCenterY(baseY as Number, scale as Float) as Number {
        return (baseY - mHeight * 0.30 * scale - mHeight * 0.02 * scale).toNumber();
    }

    // A deciduous tree with a fresh green canopy speckled with spring blossoms,
    // sized by `scale`. It rustles (sways) gently in the breeze.
    private function drawBlossomTree(dc as Dc, baseX as Number, baseY as Number, sway as Float, scale as Float) as Void {
        var w = mWidth;
        var h = mHeight;

        var trunkTopX = (baseX - w * 0.03 * scale + sway * 40 * scale).toNumber();
        var trunkTopY = (baseY - h * 0.30 * scale).toNumber();

        // Trunk (tapered, warm brown). Segment count scales with quality (#13).
        var trunkColor = 0x4A3320;
        dc.setColor(trunkColor, Graphics.COLOR_TRANSPARENT);
        var trunkSteps = (mQuality >= 2) ? 12 : ((mQuality == 1) ? 10 : 8);
        for (var i = 0; i <= trunkSteps; i++) {
            var tt = i.toFloat() / trunkSteps.toFloat();
            var x = (baseX + (trunkTopX - baseX) * tt).toNumber();
            var y = (baseY + (trunkTopY - baseY) * tt).toNumber();
            var r = (8.0 * scale - 5.0 * scale * tt).toNumber();
            if (r < 2) { r = 2; }
            dc.fillCircle(x, y, r);
        }

        // A couple of branches reaching into the canopy
        dc.setPenWidth(3);
        dc.setColor(trunkColor, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(trunkTopX, (trunkTopY + h * 0.06 * scale).toNumber(), (trunkTopX - w * 0.07 * scale).toNumber(), (trunkTopY - h * 0.01 * scale).toNumber());
        dc.drawLine(trunkTopX, (trunkTopY + h * 0.09 * scale).toNumber(), (trunkTopX + w * 0.06 * scale).toNumber(), (trunkTopY + h * 0.01 * scale).toNumber());
        dc.setPenWidth(1);

        // Canopy - overlapping foliage blobs in fresh spring greens
        var cxC = (trunkTopX + sway * 20).toNumber();
        var cyC = (trunkTopY - h * 0.02 * scale).toNumber();
        // blob layout: [dxFrac, dyFrac, rFrac, colorIndex]
        var colors = [0x4E8A36, 0x6BA84E, 0x82C062, 0x5A9A40, 0x76B458] as Array<Number>;
        var bx  = [ 0.00, -0.07,  0.07, -0.03,  0.05,  0.00, -0.09,  0.09,  0.03] as Array<Float>;
        var by  = [-0.02,  0.01,  0.00, -0.06, -0.05,  0.05, -0.02, -0.03,  0.06] as Array<Float>;
        var br  = [ 0.10,  0.085, 0.085, 0.075, 0.08,  0.075, 0.06,  0.06,  0.07] as Array<Float>;
        var ci  = [ 1,     0,     2,     3,     2,     4,     0,     3,     1] as Array<Number>;
        for (var i = 0; i < bx.size(); i++) {
            var x = (cxC + bx[i] * w * scale + sway * 15).toNumber();
            var y = (cyC + by[i] * h * scale).toNumber();
            var r = (br[i] * w * scale).toNumber();
            dc.setColor(colors[ci[i]], Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(x, y, r);
        }

        // Blossom speckle - little pink/white dots tucked into the canopy
        var blossom = [0xFFC0D8, 0xFFF2F6, 0xF8B0CE] as Array<Number>;
        var dxb = [-0.06, 0.04, -0.01, 0.08, -0.08, 0.02, 0.06] as Array<Float>;
        var dyb = [-0.03, -0.05, 0.02, -0.01, 0.03, 0.05, -0.06] as Array<Float>;
        var br2 = (w * 0.012 * scale).toNumber();
        if (br2 < 2) { br2 = 2; }
        for (var i = 0; i < dxb.size(); i++) {
            var x = (cxC + dxb[i] * w * scale + sway * 15).toNumber();
            var y = (cyC + dyb[i] * h * scale).toNumber();
            dc.setColor(blossom[i % blossom.size()], Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(x, y, br2);
        }
    }

    // A small stylized blossom petal (rounded teardrop). When `outline` is set it
    // gets a black border in 8 directions, just like the text, so it stays legible.
    private function drawPetal(dc as Dc, x as Number, y as Number, r as Number, color as Number, outline as Boolean) as Void {
        if (r < 3) { r = 3; }

        if (outline && !mLowPower) {
            drawPetalShape(dc, x - 1, y - 1, r, 0x000000);
            drawPetalShape(dc, x + 1, y - 1, r, 0x000000);
            drawPetalShape(dc, x - 1, y + 1, r, 0x000000);
            drawPetalShape(dc, x + 1, y + 1, r, 0x000000);
            drawPetalShape(dc, x - 1, y,     r, 0x000000);
            drawPetalShape(dc, x + 1, y,     r, 0x000000);
            drawPetalShape(dc, x,     y - 1, r, 0x000000);
            drawPetalShape(dc, x,     y + 1, r, 0x000000);
        }

        drawPetalShape(dc, x, y, r, color);
    }

    private function drawPetalShape(dc as Dc, x as Number, y as Number, r as Number, bodyColor as Number) as Void {
        // A petal: two overlapping circles forming a soft teardrop, with a small
        // notch implied by the rounded top.
        dc.setColor(bodyColor, Graphics.COLOR_TRANSPARENT);
        var rr = (r * 0.6).toNumber();
        if (rr < 2) { rr = 2; }
        dc.fillCircle(x - (rr / 2), y, rr);
        dc.fillCircle(x + (rr / 2), y, rr);
        dc.fillPolygon([
            [x - rr, y],
            [x + rr, y],
            [x, y + (r * 0.9).toNumber()]
        ] as Array<Array>);
    }

    // ------------------------------------------------------------ Critters

    // Decide which little visitor (if any) is crossing the screen right now.
    // Returns [type, dir, frac, seed] or null. At most one critter is ever active,
    // and quiet periods leave the meadow empty so it stays calm ("once in a while").
    private function computeCritter(hour as Number, min as Number, sec as Number, isNight as Boolean) as Array or Null {
        var PERIOD = 38.0;  // a visitor may appear once per this many seconds
        var CROSS  = 8.0;   // how long the crossing animation lasts

        var tDay = (hour * 3600 + min * 60 + sec).toFloat();
        var period = (tDay / PERIOD).toNumber();
        var local = tDay - period * PERIOD;

        // ~1 in 5 windows is a quiet stretch with no visitor at all.
        if (period % 5 == 0) { return null; }
        if (local >= CROSS) { return null; }

        var frac = local / CROSS;          // 0..1 progress across the screen
        var dir = ((period * 31 + 7) % 2 == 0) ? 1 : -1;
        var sel = (period * 17 + 5) % 4;

        var type;
        if (isNight) {
            // night pool: hedgehog, fox, bat, owl - the two nocturnal flyers
            // (no songbirds at night).
            var nightPool = [CR_HEDGEHOG, CR_FOX, CR_BAT, CR_OWL] as Array<Number>;
            type = nightPool[sel];
        } else {
            // day pool: rabbit, songbird flock, butterfly (rabbit weighted)
            var dayPool = [CR_RABBIT, CR_BIRD, CR_RABBIT, CR_BUTTERFLY] as Array<Number>;
            type = dayPool[sel];
        }
        return [type, dir, frac, period] as Array;
    }

    private function isSkyCritter(type as Number) as Boolean {
        return type == CR_BIRD || type == CR_BUTTERFLY || type == CR_BAT || type == CR_OWL;
    }

    // Draw the active critter. `skyPass` is true when called in the sky layer
    // (behind hills/trees) and false in the ground layer (in front of the grove).
    private function drawCritter(dc as Dc, crit as Array, skyPass as Boolean) as Void {
        var w = mWidth;
        var h = mHeight;
        var type = crit[0] as Number;
        var dir = crit[1] as Number;
        var frac = crit[2] as Float;
        var seed = crit[3] as Number;

        var margin = (w * 0.18).toNumber();
        var span = w + 2 * margin;
        var x;
        if (dir == 1) {
            x = (-margin + frac * span).toNumber();
        } else {
            x = (w + margin - frac * span).toNumber();
        }

        var phase = frac * Math.PI;  // 0..PI over the crossing, for gentle bobbing

        if (type == CR_RABBIT) {
            var groundY = (h * 0.905).toNumber();
            var hop = (fabs(Math.sin(frac * Math.PI * 5.0)) * h * 0.05).toNumber();
            drawRabbit(dc, x, groundY - hop, dir, (w * 0.045).toNumber());
        } else if (type == CR_HEDGEHOG) {
            var groundY = (h * 0.915).toNumber();
            drawHedgehog(dc, x, groundY, dir, (w * 0.042).toNumber());
        } else if (type == CR_FOX) {
            var groundY = (h * 0.905).toNumber();
            var bob = (fabs(Math.sin(frac * Math.PI * 6.0)) * 3).toNumber();
            drawFox(dc, x, groundY - bob, dir, (w * 0.05).toNumber());
        } else if (type == CR_BIRD) {
            var skyY = (h * 0.20 + (seed % 3) * (h * 0.045)).toNumber();
            drawBirdFlock(dc, x, skyY, dir, seed, frac);
        } else if (type == CR_BUTTERFLY) {
            var skyY = (h * 0.30 + Math.sin(frac * Math.PI * 6.0) * h * 0.06).toNumber();
            drawButterfly(dc, x, skyY, dir, frac, (w * 0.026).toNumber());
        } else if (type == CR_BAT) {
            var skyY = (h * 0.20 + (seed % 3) * (h * 0.045)).toNumber();
            drawBat(dc, x, skyY, dir, frac, (w * 0.034).toNumber());
        } else if (type == CR_OWL) {
            var skyY = (h * 0.22 + (seed % 2) * (h * 0.05)).toNumber();
            drawOwl(dc, x, skyY, dir, frac, (w * 0.05).toNumber());
        }
    }

    // ---- Ground critters (drawn with a dark outline for legibility) ----

    private function drawRabbit(dc as Dc, x as Number, y as Number, dir as Number, s as Number) as Void {
        if (s < 6) { s = 6; }
        // black outline (4 diagonal offsets)
        rabbitSil(dc, x - 1, y - 1, dir, s, 0x000000);
        rabbitSil(dc, x + 1, y - 1, dir, s, 0x000000);
        rabbitSil(dc, x - 1, y + 1, dir, s, 0x000000);
        rabbitSil(dc, x + 1, y + 1, dir, s, 0x000000);
        // body
        rabbitSil(dc, x, y, dir, s, 0xCFC2AE);
        // tail puff
        dc.setColor(0xFFFFFF, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x - dir * s).toNumber(), (y - s * 0.1).toNumber(), (s * 0.35).toNumber());
        // eye
        dc.setColor(0x201810, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x + dir * s).toNumber(), (y - s * 0.45).toNumber(), 1);
    }

    private function rabbitSil(dc as Dc, x as Number, y as Number, dir as Number, s as Number, c as Number) as Void {
        dc.setColor(c, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x - dir * s * 0.5).toNumber(), y, (s * 0.9).toNumber());           // haunch
        dc.fillCircle((x + dir * s * 0.3).toNumber(), (y - s * 0.1).toNumber(), (s * 0.75).toNumber()); // body
        dc.fillCircle((x + dir * s * 1.0).toNumber(), (y - s * 0.45).toNumber(), (s * 0.45).toNumber()); // head
        // two upright ears
        var ex = (x + dir * s * 1.0).toNumber();
        var et = (y - s * 0.45).toNumber();
        dc.fillPolygon([
            [(ex - dir * s * 0.1).toNumber(), et],
            [(ex - dir * s * 0.05).toNumber(), (et - s * 1.1).toNumber()],
            [(ex + dir * s * 0.2).toNumber(), (et - s * 0.2).toNumber()]
        ] as Array<Array>);
        dc.fillPolygon([
            [(ex + dir * s * 0.25).toNumber(), et],
            [(ex + dir * s * 0.45).toNumber(), (et - s * 1.0).toNumber()],
            [(ex + dir * s * 0.5).toNumber(), (et - s * 0.1).toNumber()]
        ] as Array<Array>);
    }

    private function drawHedgehog(dc as Dc, x as Number, y as Number, dir as Number, s as Number) as Void {
        if (s < 6) { s = 6; }
        // black outline
        hedgehogSil(dc, x - 1, y - 1, dir, s, 0x000000);
        hedgehogSil(dc, x + 1, y - 1, dir, s, 0x000000);
        hedgehogSil(dc, x - 1, y + 1, dir, s, 0x000000);
        hedgehogSil(dc, x + 1, y + 1, dir, s, 0x000000);
        // spiky body
        hedgehogSil(dc, x, y, dir, s, 0x6E5638);
        // little pale face
        dc.setColor(0xD8C6AE, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x + dir * s * 1.0).toNumber(), (y - s * 0.1).toNumber(), (s * 0.4).toNumber());
        // nose + eye
        dc.setColor(0x201008, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x + dir * s * 1.35).toNumber(), y, 2);
        dc.fillCircle((x + dir * s * 0.95).toNumber(), (y - s * 0.25).toNumber(), 1);
    }

    private function hedgehogSil(dc as Dc, x as Number, y as Number, dir as Number, s as Number, c as Number) as Void {
        dc.setColor(c, Graphics.COLOR_TRANSPARENT);
        // domed body
        dc.fillCircle(x, (y - s * 0.2).toNumber(), s);
        dc.fillRectangle((x - s).toNumber(), (y - s * 0.2).toNumber(), (2 * s).toNumber(), (s * 0.6).toNumber());
        // spikes radiating from the back
        dc.setPenWidth(2);
        for (var i = 0; i < 7; i++) {
            var a = Math.PI + (i * Math.PI / 6.0);  // upper hemisphere
            var bx = x + (s * 0.8 * Math.cos(a)).toNumber();
            var by = (y - s * 0.2).toNumber() + (s * 0.8 * Math.sin(a)).toNumber();
            var tx = x + (s * 1.35 * Math.cos(a)).toNumber();
            var ty = (y - s * 0.2).toNumber() + (s * 1.35 * Math.sin(a)).toNumber();
            dc.drawLine(bx, by, tx, ty);
        }
        dc.setPenWidth(1);
    }

    private function drawFox(dc as Dc, x as Number, y as Number, dir as Number, s as Number) as Void {
        if (s < 7) { s = 7; }
        // black outline
        foxSil(dc, x - 1, y - 1, dir, s, 0x000000);
        foxSil(dc, x + 1, y - 1, dir, s, 0x000000);
        foxSil(dc, x - 1, y + 1, dir, s, 0x000000);
        foxSil(dc, x + 1, y + 1, dir, s, 0x000000);
        // orange body
        foxSil(dc, x, y, dir, s, 0xD9702A);
        // white tail tip
        dc.setColor(0xF4ECE0, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x - dir * s * 1.4).toNumber(), (y - s * 0.35).toNumber(), (s * 0.28).toNumber());
        // white cheek + dark eye/nose
        dc.setColor(0xF4ECE0, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x + dir * s * 1.15).toNumber(), (y - s * 0.05).toNumber(), (s * 0.22).toNumber());
        dc.setColor(0x1A0E06, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x + dir * s * 1.45).toNumber(), (y - s * 0.1).toNumber(), 2);
        dc.fillCircle((x + dir * s * 0.95).toNumber(), (y - s * 0.45).toNumber(), 1);
    }

    private function foxSil(dc as Dc, x as Number, y as Number, dir as Number, s as Number, c as Number) as Void {
        dc.setColor(c, Graphics.COLOR_TRANSPARENT);
        // elongated body
        dc.fillRoundedRectangle((x - s).toNumber(), (y - s * 0.45).toNumber(), (2 * s).toNumber(), (s * 0.9).toNumber(), (s * 0.4).toNumber());
        // chest / head front
        dc.fillCircle((x + dir * s * 1.05).toNumber(), (y - s * 0.15).toNumber(), (s * 0.5).toNumber());
        // pointed snout
        dc.fillPolygon([
            [(x + dir * s * 1.2).toNumber(), (y - s * 0.3).toNumber()],
            [(x + dir * s * 1.6).toNumber(), (y - s * 0.05).toNumber()],
            [(x + dir * s * 1.2).toNumber(), (y + s * 0.15).toNumber()]
        ] as Array<Array>);
        // ears
        dc.fillPolygon([
            [(x + dir * s * 0.8).toNumber(), (y - s * 0.5).toNumber()],
            [(x + dir * s * 0.95).toNumber(), (y - s * 1.05).toNumber()],
            [(x + dir * s * 1.15).toNumber(), (y - s * 0.5).toNumber()]
        ] as Array<Array>);
        // bushy tail sweeping back
        dc.fillCircle((x - dir * s * 1.25).toNumber(), (y - s * 0.25).toNumber(), (s * 0.55).toNumber());
        // legs
        dc.fillRectangle((x + dir * s * 0.5 - 1).toNumber(), (y + s * 0.3).toNumber(), 2, (s * 0.5).toNumber());
        dc.fillRectangle((x - dir * s * 0.4 - 1).toNumber(), (y + s * 0.3).toNumber(), 2, (s * 0.5).toNumber());
    }

    // ---- Sky critters ----

    // A little flock of 2-3 songbirds, each a simple flapping "M" gull shape.
    private function drawBirdFlock(dc as Dc, x as Number, y as Number, dir as Number, seed as Number, frac as Float) as Void {
        var s = (mWidth * 0.022).toNumber();
        if (s < 4) { s = 4; }
        var n = 2 + (seed % 2);  // 2 or 3 birds
        var offs = [[0, 0], [-1.6, 0.7], [1.5, 0.9]] as Array<Array>;
        for (var i = 0; i < n; i++) {
            var bx = (x + dir * offs[i][0] * s * 2).toNumber();
            var by = (y + offs[i][1] * s * 2).toNumber();
            // each bird flaps on a slightly different beat
            var flap = Math.sin(frac * Math.PI * 10.0 + i * 1.1);
            drawBird(dc, bx, by, s, flap);
        }
    }

    private function drawBird(dc as Dc, x as Number, y as Number, s as Number, flap as Float) as Void {
        var wingY = (y - flap * s * 0.6).toNumber();   // wing tips rise/fall as it flaps
        dc.setColor(0x2A2A33, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine((x - s * 1.4).toNumber(), wingY, x, (y + s * 0.2).toNumber());
        dc.drawLine(x, (y + s * 0.2).toNumber(), (x + s * 1.4).toNumber(), wingY);
        dc.setPenWidth(1);
    }

    private function drawButterfly(dc as Dc, x as Number, y as Number, dir as Number, frac as Float, s as Number) as Void {
        if (s < 5) { s = 5; }
        // wing "openness" flutters as it flies
        var open = 0.55 + 0.45 * fabs(Math.sin(frac * Math.PI * 14.0));
        var ww = (s * open).toNumber();
        if (ww < 2) { ww = 2; }

        // thin dark outline via a slightly larger dark pair behind the wings
        butterflyWings(dc, x, y, ww + 1, s + 1, 0x000000, 0x000000);
        // colored wings (pink uppers, lavender lowers)
        butterflyWings(dc, x, y, ww, s, 0xFF8FBF, 0xE6A8E0);

        // body
        dc.setColor(0x201018, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle((x - 1).toNumber(), (y - s * 0.7).toNumber(), 2, (s * 1.4).toNumber(), 1);
        // antennae
        dc.setPenWidth(1);
        dc.drawLine(x, (y - s * 0.7).toNumber(), (x - 3).toNumber(), (y - s * 1.1).toNumber());
        dc.drawLine(x, (y - s * 0.7).toNumber(), (x + 3).toNumber(), (y - s * 1.1).toNumber());
    }

    private function butterflyWings(dc as Dc, x as Number, y as Number, ww as Number, s as Number, upper as Number, lower as Number) as Void {
        // upper wings
        dc.setColor(upper, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x - ww).toNumber(), (y - s * 0.4).toNumber(), (s * 0.7).toNumber());
        dc.fillCircle((x + ww).toNumber(), (y - s * 0.4).toNumber(), (s * 0.7).toNumber());
        // lower wings
        dc.setColor(lower, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x - ww * 0.8).toNumber(), (y + s * 0.45).toNumber(), (s * 0.55).toNumber());
        dc.fillCircle((x + ww * 0.8).toNumber(), (y + s * 0.45).toNumber(), (s * 0.55).toNumber());
    }

    // A little bat flitting across the night sky - the classic nocturnal flyer
    // (birds don't fly at night). Drawn in a moonlit slate so it reads against the
    // dark sky, with fast scalloped wingbeats.
    private function drawBat(dc as Dc, x as Number, y as Number, dir as Number, frac as Float, s as Number) as Void {
        if (s < 6) { s = 6; }
        var flap = Math.sin(frac * Math.PI * 18.0);   // fast, fluttery wingbeat
        // subtle dark outline for definition
        batSil(dc, x - 1, y - 1, s, flap, 0x141020);
        batSil(dc, x + 1, y + 1, s, flap, 0x141020);
        // moonlit slate body + wings
        batSil(dc, x, y, s, flap, 0x564E6E);
    }

    private function batSil(dc as Dc, x as Number, y as Number, s as Number, flap as Float, c as Number) as Void {
        dc.setColor(c, Graphics.COLOR_TRANSPARENT);
        // small body
        dc.fillCircle(x, y, (s * 0.45).toNumber());
        // two pointed ears
        dc.fillPolygon([
            [(x - s * 0.3).toNumber(), (y - s * 0.3).toNumber()],
            [(x - s * 0.15).toNumber(), (y - s * 0.8).toNumber()],
            [x, (y - s * 0.3).toNumber()]
        ] as Array<Array>);
        dc.fillPolygon([
            [x, (y - s * 0.3).toNumber()],
            [(x + s * 0.15).toNumber(), (y - s * 0.8).toNumber()],
            [(x + s * 0.3).toNumber(), (y - s * 0.3).toNumber()]
        ] as Array<Array>);
        // scalloped membranous wings (tips rise/fall fast with the flap)
        var tipY = (y - flap * s * 0.7).toNumber();
        // left wing
        dc.fillPolygon([
            [x, (y - s * 0.1).toNumber()],
            [(x - s * 1.1).toNumber(), tipY],
            [(x - s * 1.9).toNumber(), (y - flap * s * 0.4).toNumber()],
            [(x - s * 1.4).toNumber(), (y + s * 0.45).toNumber()],
            [(x - s * 0.7).toNumber(), (y + s * 0.15).toNumber()],
            [(x - s * 0.3).toNumber(), (y + s * 0.4).toNumber()]
        ] as Array<Array>);
        // right wing
        dc.fillPolygon([
            [x, (y - s * 0.1).toNumber()],
            [(x + s * 1.1).toNumber(), tipY],
            [(x + s * 1.9).toNumber(), (y - flap * s * 0.4).toNumber()],
            [(x + s * 1.4).toNumber(), (y + s * 0.45).toNumber()],
            [(x + s * 0.7).toNumber(), (y + s * 0.15).toNumber()],
            [(x + s * 0.3).toNumber(), (y + s * 0.4).toNumber()]
        ] as Array<Array>);
    }

    // A wide-winged owl gliding across the night sky, with a round face and big
    // eyes so it's recognizable (and clearly not just a bird).
    private function drawOwl(dc as Dc, x as Number, y as Number, dir as Number, frac as Float, s as Number) as Void {
        if (s < 7) { s = 7; }
        var flap = Math.sin(frac * Math.PI * 6.0);   // slow, gliding wingbeat
        // black outline
        owlSil(dc, x - 1, y - 1, s, flap, 0x000000);
        owlSil(dc, x + 1, y + 1, s, flap, 0x000000);
        // body + wings
        owlSil(dc, x, y, s, flap, 0x6B5A44);
        // face disc + big eyes
        dc.setColor(0x9A8870, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, (y - s * 0.1).toNumber(), (s * 0.6).toNumber());
        dc.setColor(0xFAF4E2, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x - s * 0.25).toNumber(), (y - s * 0.15).toNumber(), (s * 0.22).toNumber());
        dc.fillCircle((x + s * 0.25).toNumber(), (y - s * 0.15).toNumber(), (s * 0.22).toNumber());
        dc.setColor(0x1A120A, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x - s * 0.25).toNumber(), (y - s * 0.15).toNumber(), 2);
        dc.fillCircle((x + s * 0.25).toNumber(), (y - s * 0.15).toNumber(), 2);
        // little beak
        dc.setColor(0xE0A030, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([
            [(x - 2).toNumber(), (y + s * 0.05).toNumber()],
            [(x + 2).toNumber(), (y + s * 0.05).toNumber()],
            [x, (y + s * 0.3).toNumber()]
        ] as Array<Array>);
    }

    private function owlSil(dc as Dc, x as Number, y as Number, s as Number, flap as Float, c as Number) as Void {
        dc.setColor(c, Graphics.COLOR_TRANSPARENT);
        // rounded body
        dc.fillCircle(x, y, (s * 0.7).toNumber());
        // ear tufts
        dc.fillPolygon([
            [(x - s * 0.55).toNumber(), (y - s * 0.5).toNumber()],
            [(x - s * 0.35).toNumber(), (y - s * 1.0).toNumber()],
            [(x - s * 0.1).toNumber(), (y - s * 0.55).toNumber()]
        ] as Array<Array>);
        dc.fillPolygon([
            [(x + s * 0.1).toNumber(), (y - s * 0.55).toNumber()],
            [(x + s * 0.35).toNumber(), (y - s * 1.0).toNumber()],
            [(x + s * 0.55).toNumber(), (y - s * 0.5).toNumber()]
        ] as Array<Array>);
        // broad gliding wings (tips rise/fall with the slow flap)
        var tipY = (y - flap * s * 0.5).toNumber();
        dc.fillPolygon([
            [x, (y - s * 0.2).toNumber()],
            [(x - s * 1.7).toNumber(), tipY],
            [(x - s * 0.5).toNumber(), (y + s * 0.4).toNumber()]
        ] as Array<Array>);
        dc.fillPolygon([
            [x, (y - s * 0.2).toNumber()],
            [(x + s * 1.7).toNumber(), tipY],
            [(x + s * 0.5).toNumber(), (y + s * 0.4).toNumber()]
        ] as Array<Array>);
    }

    // ---- Bee seconds marker ----

    // A small black-outlined bumblebee, used as the seconds indicator. Its wings
    // buzz (toggle) with the seconds so it always looks alive.
    private function drawBee(dc as Dc, x as Number, y as Number, s as Number, sec as Number) as Void {
        if (s < 6) { s = 6; }

        // 8-direction black outline so it reads on top of the time/date
        beeSil(dc, x - 1, y - 1, s, 0x000000, 0x000000);
        beeSil(dc, x + 1, y - 1, s, 0x000000, 0x000000);
        beeSil(dc, x - 1, y + 1, s, 0x000000, 0x000000);
        beeSil(dc, x + 1, y + 1, s, 0x000000, 0x000000);
        beeSil(dc, x - 1, y,     s, 0x000000, 0x000000);
        beeSil(dc, x + 1, y,     s, 0x000000, 0x000000);
        beeSil(dc, x,     y - 1, s, 0x000000, 0x000000);
        beeSil(dc, x,     y + 1, s, 0x000000, 0x000000);

        // wings (translucent-looking pale ovals) - buzz position alternates by second
        var wy = ((sec % 2) == 0) ? (y - s * 0.7).toNumber() : (y - s * 0.5).toNumber();
        dc.setColor(0xEAF2FF, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x - s * 0.5).toNumber(), wy, (s * 0.45).toNumber());
        dc.fillCircle((x + s * 0.5).toNumber(), wy, (s * 0.45).toNumber());

        // body (golden) + black stripes
        beeSil(dc, x, y, s, 0xF6C82E, 0x201608);
    }

    private function beeSil(dc as Dc, x as Number, y as Number, s as Number, body as Number, stripe as Number) as Void {
        // oval body
        dc.setColor(body, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle((x - s * 0.9).toNumber(), (y - s * 0.55).toNumber(), (s * 1.8).toNumber(), (s * 1.1).toNumber(), (s * 0.45).toNumber());
        // stripes
        dc.setColor(stripe, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle((x - s * 0.25).toNumber(), (y - s * 0.55).toNumber(), (s * 0.3).toNumber(), (s * 1.1).toNumber());
        dc.fillRectangle((x + s * 0.35).toNumber(), (y - s * 0.55).toNumber(), (s * 0.3).toNumber(), (s * 1.1).toNumber());
        // head
        dc.setColor(stripe, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle((x - s * 1.0).toNumber(), y, (s * 0.45).toNumber());
    }

    private function drawSpringBezel(dc as Dc, gx as Number, gy as Number, r as Number, lit as Boolean) as Void {
        var leaf      = lit ? 0xBFE89A : 0x5A7A4A;
        var pale      = lit ? 0xEAFFD6 : 0xA8C49A;
        var glowColor = lit ? 0x8FCB6A : 0x2E5A22;

        if (lit) {
            dc.setPenWidth(4);
            dc.setColor(scaleColor(glowColor, 0.4), Graphics.COLOR_TRANSPARENT);
            dc.drawCircle(gx, gy, r + 2);
        }

        dc.setPenWidth(3);
        dc.setColor(pale, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(gx, gy, r + 1);

        dc.setPenWidth(1);
        dc.setColor(leaf, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(gx, gy, r - 1);
    }

    // Liquid-fill globe.
    function drawGlobe(dc as Dc, gx as Number, gy as Number, r as Number,
                       value as Number, available as Boolean,
                       bright as Number, dark as Number, rim as Number, glow as Number) as Void {
        if (mLowPower) {
            drawGlobeLowPower(dc, gx, gy, r, value, available, rim);
            return;
        }

        // 1. Soft outer glow
        if (available && value > 0 && !mFlatGlobes) {
            dc.setPenWidth(3);
            dc.setColor(scaleColor(glow, 0.60), Graphics.COLOR_TRANSPARENT);
            dc.drawCircle(gx, gy, r + 2);
            dc.setPenWidth(2);
            dc.setColor(scaleColor(glow, 0.30), Graphics.COLOR_TRANSPARENT);
            dc.drawCircle(gx, gy, r + 5);
        }

        // 2. Dark glass sphere base.
        dc.setColor(scaleColor(dark, 0.55), Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(gx, gy, r);

        // 3. Liquid fill
        if (available && value > 0) {
            var v = value;
            if (v > 100) { v = 100; }
            var fillH = (2.0 * r) * v / 100.0;
            var surfaceY = ((gy + r) - fillH).toNumber();
            var bottomY = gy + r - 1;
            var flatTop = bright;
            var flatBottom = lerpColor(bright, dark, 0.5);
            var step = 2;
            for (var y = surfaceY; y <= bottomY; y += step) {
                var half = chordHalf(r - 1, y - gy);
                if (half < 1) { continue; }
                var depth = (y - surfaceY).toFloat() / fillH;
                var c;
                if (mFlatGlobes) {
                    c = (depth < 0.55) ? flatTop : flatBottom;
                } else {
                    var tt = 1.0 - depth;
                    if (tt < 0.0) { tt = 0.0; }
                    if (tt > 1.0) { tt = 1.0; }
                    c = lerpColor(dark, bright, tt);
                }
                dc.setColor(c, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(gx - half, y, 2 * half, step);
            }

            // Bright core
            if (fillH > r * 0.5 && !mFlatGlobes) {
                var coreY = (gy + r - fillH * 0.45).toNumber();
                dc.setColor(lerpColor(bright, 0xFFFFFF, 0.10), Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(gx, coreY, (r * 0.22).toNumber());
                dc.setColor(lerpColor(bright, 0xFFFFFF, 0.22), Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(gx, coreY, (r * 0.10).toNumber());
            }

            // Bright meniscus line
            var mHalf = chordHalf(r, surfaceY - gy);
            if (mHalf > 1) {
                dc.setPenWidth(2);
                dc.setColor(lerpColor(bright, 0xFFFFFF, 0.35), Graphics.COLOR_TRANSPARENT);
                dc.drawLine(gx - mHalf, surfaceY, gx + mHalf, surfaceY);
            }
        }

        // 4. Specular glass highlight
        if (available) {
            dc.setColor(0xFFFFFF, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(gx - (r * 0.34).toNumber(), gy - (r * 0.42).toNumber(), (r * 0.12).toNumber());
        }

        // 5. Bezel
        drawSpringBezel(dc, gx, gy, r, (available && value > 0));
    }

    // Burn-in-safe globe: just a thin dim ring + a thin fluid-level line.
    function drawGlobeLowPower(dc as Dc, gx as Number, gy as Number, r as Number,
                               value as Number, available as Boolean, rim as Number) as Void {
        dc.setPenWidth(1);
        dc.setColor(scaleColor(rim, 0.45), Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(gx, gy, r);
        if (available && value > 0) {
            var v = value;
            if (v > 100) { v = 100; }
            var surfaceY = ((gy + r) - (2.0 * r) * v / 100.0).toNumber();
            var half = chordHalf(r, surfaceY - gy);
            if (half > 1) {
                dc.setColor(scaleColor(rim, 0.65), Graphics.COLOR_TRANSPARENT);
                dc.drawLine(gx - half, surfaceY, gx + half, surfaceY);
            }
        }
    }

    // Steps progress bar
    function drawXpBar(dc as Dc, cx as Number, y as Number, barW as Number, barH as Number, frac as Float) as Void {
        var x = cx - barW / 2;
        var top = y - barH / 2;
        var rad = barH / 2;

        if (frac < 0.0) { frac = 0.0; }
        if (frac > 1.0) { frac = 1.0; }
        var fw = (barW * frac).toNumber();

        if (mLowPower) {
            dc.setPenWidth(1);
            dc.setColor(scaleColor(C_XP_FILL, 0.40), Graphics.COLOR_TRANSPARENT);
            dc.drawRoundedRectangle(x, top, barW, barH, rad);
            if (fw > 2) {
                dc.setColor(scaleColor(C_XP_FILL, 0.55), Graphics.COLOR_TRANSPARENT);
                dc.drawLine(x + 2, y, x + fw - 2, y);
            }
            return;
        }

        // Track (dark earth)
        dc.setColor(C_XP_TRACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x, top, barW, barH, rad);

        // Fill (meadow-green progress)
        if (frac > 0.0) {
            if (fw < barH) { fw = barH; }
            if (fw > barW) { fw = barW; }
            dc.setColor(C_XP_FILL, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(x, top, fw, barH, rad);
        }

        // Pale frame + blossom end caps
        dc.setPenWidth(1);
        dc.setColor(C_XP_BORDER, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x, top, barW, barH, rad);

        dc.setColor(C_XP_BRIGHT, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x - 2, y, 3);
        dc.fillCircle(x + barW + 2, y, 3);
    }

    // ------------------------------------------------------------------- Data

    function getStepFraction() as Float {
        var info = (mActInfo != null) ? mActInfo : ActivityMonitor.getInfo();
        if (info == null || info.steps == null) { return 0.0; }
        var steps = info.steps;
        var goal = mStepGoalOverride;
        if (goal <= 0) {
            if (info.stepGoal != null && info.stepGoal > 0) {
                goal = info.stepGoal;
            } else {
                goal = 10000;
            }
        }
        if (goal <= 0) { return 0.0; }
        var f = steps.toFloat() / goal.toFloat();
        if (f > 1.0) { f = 1.0; }
        return f;
    }

    function getBodyBattery() as Number or Null {
        try {
            if ((Toybox has :SensorHistory) && (SensorHistory has :getBodyBatteryHistory)) {
                var iter = SensorHistory.getBodyBatteryHistory({
                    :period => 1,
                    :order => SensorHistory.ORDER_NEWEST_FIRST
                });
                if (iter != null) {
                    var sample = iter.next();
                    if (sample != null && sample.data != null) {
                        var v = sample.data.toNumber();
                        if (v < 0) { v = 0; }
                        if (v > 100) { v = 100; }
                        return v;
                    }
                }
            }
        } catch (e) {
            // fall through
        }
        return null;
    }

    // Current heart rate in BPM. The sensor reading is cached and refreshed at
    // most once every ~10 seconds to stay within the watch-face power budget.
    // Returns null when no recent reading is available.
    function getHeartRate() as Number or Null {
        var nowSec = Time.now().value();
        if (mCachedHr != null && (nowSec - mHrLastSec) < 10) {
            return mCachedHr;
        }
        mHrLastSec = nowSec;
        try {
            if (Toybox has :Activity) {
                var info = Activity.getActivityInfo();
                if (info != null && info.currentHeartRate != null) {
                    mCachedHr = info.currentHeartRate;
                    return mCachedHr;
                }
            }
            if ((Toybox has :ActivityMonitor) && (ActivityMonitor has :getHeartRateHistory)) {
                var it = ActivityMonitor.getHeartRateHistory(1, true);
                if (it != null) {
                    var s = it.next();
                    if (s != null && s.heartRate != null && s.heartRate != ActivityMonitor.INVALID_HR_SAMPLE) {
                        mCachedHr = s.heartRate;
                        return mCachedHr;
                    }
                }
            }
        } catch (e) {
            // fall through
        }
        return mCachedHr;
    }

    function getDeviceBattery() as Number {
        var stats = System.getSystemStats();
        return (stats.battery != null) ? stats.battery.toNumber() : 0;
    }

    function getSteps() as Number {
        var info = (mActInfo != null) ? mActInfo : ActivityMonitor.getInfo();
        return (info != null && info.steps != null) ? info.steps : 0;
    }

    function getCalories() as Number {
        var info = (mActInfo != null) ? mActInfo : ActivityMonitor.getInfo();
        return (info != null && info.calories != null) ? info.calories : 0;
    }

    // --------------------------------------------------------- Complications

    // Draw one configurable complication (icon + value) centered on cx.
    private function drawComplication(dc as Dc, cx as Number, y as Number, opt as Number) as Void {
        if (opt == COMP_OFF) { return; }

        var valStr = "--";
        var level = -1;
        var accent = 0xFFFFFF;

        if (opt == COMP_HR) {
            var hr = getHeartRate();
            valStr = (hr != null) ? hr.format("%d") : "--";
            accent = 0xFF6F91;            // rose heart
        } else if (opt == COMP_BODY) {
            var bb = getBodyBattery();
            valStr = (bb != null) ? bb.format("%d") + "%" : "--";
            accent = 0x7BC86C;            // spring-green bolt
        } else if (opt == COMP_BATTERY) {
            var b = getDeviceBattery();
            valStr = b.format("%d") + "%";
            level = b;
            accent = 0x5AB6E6;            // sky-blue battery
        } else if (opt == COMP_STEPS) {
            valStr = getSteps().format("%d");
            accent = 0x8FCB6A;            // meadow-green boot
        } else if (opt == COMP_CALORIES) {
            valStr = getCalories().format("%d");
            accent = 0xFF8A5B;            // coral flame
        } else {
            return;
        }

        var textColor = mLowPower ? 0x6E6E6E : 0xFFFFFF;
        var iconColor = mLowPower ? 0x6E6E6E : accent;

        var textWidth = dc.getTextWidthInPixels(valStr, mFontLabel);
        var totalW = 16 + 6 + textWidth;
        var startX = cx - totalW / 2;

        drawComplicationIcon(dc, opt, startX + 8, y, iconColor, level);
        drawTextWithOutline(dc, startX + 22, y, mFontLabel, valStr,
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER, textColor);
    }

    private function drawComplicationIcon(dc as Dc, kind as Number, x as Number, y as Number, color as Number, level as Number) as Void {
        if (kind == COMP_HR) {
            drawHeartIcon(dc, x, y, color);
        } else if (kind == COMP_BODY) {
            drawBoltIcon(dc, x, y, color);
        } else if (kind == COMP_BATTERY) {
            drawBatteryIcon(dc, x, y, color, level);
        } else if (kind == COMP_STEPS) {
            drawBootIcon(dc, x, y, color);
        } else if (kind == COMP_CALORIES) {
            drawFlameIcon(dc, x, y, color);
        }
    }

    // Body Battery -> lightning bolt (energy).
    private function drawBoltIcon(dc as Dc, x as Number, y as Number, color as Number) as Void {
        if (mLowPower) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            drawBoltShape(dc, x, y);
            return;
        }
        dc.setColor(0x000000, Graphics.COLOR_TRANSPARENT);
        drawBoltShape(dc, x - 1, y - 1);
        drawBoltShape(dc, x + 1, y - 1);
        drawBoltShape(dc, x - 1, y + 1);
        drawBoltShape(dc, x + 1, y + 1);
        drawBoltShape(dc, x - 1, y);
        drawBoltShape(dc, x + 1, y);
        drawBoltShape(dc, x,     y - 1);
        drawBoltShape(dc, x,     y + 1);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        drawBoltShape(dc, x, y);
    }

    private function drawBoltShape(dc as Dc, x as Number, y as Number) as Void {
        dc.fillPolygon([
            [x + 2, y - 8], [x - 5, y + 1], [x - 1, y + 1],
            [x - 2, y + 8], [x + 5, y - 2], [x + 1, y - 2]
        ] as Array<Array>);
    }

    // Steps -> boot.
    private function drawBootIcon(dc as Dc, x as Number, y as Number, color as Number) as Void {
        if (mLowPower) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            drawBootShape(dc, x, y);
            return;
        }
        dc.setColor(0x000000, Graphics.COLOR_TRANSPARENT);
        drawBootShape(dc, x - 1, y - 1);
        drawBootShape(dc, x + 1, y - 1);
        drawBootShape(dc, x - 1, y + 1);
        drawBootShape(dc, x + 1, y + 1);
        drawBootShape(dc, x - 1, y);
        drawBootShape(dc, x + 1, y);
        drawBootShape(dc, x,     y - 1);
        drawBootShape(dc, x,     y + 1);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        drawBootShape(dc, x, y);
    }

    private function drawBootShape(dc as Dc, x as Number, y as Number) as Void {
        dc.fillRoundedRectangle(x - 4, y - 7, 6, 10, 2);  // leg
        dc.fillRoundedRectangle(x - 4, y + 1, 11, 4, 2);  // foot
    }

    // Calories -> flame.
    private function drawFlameIcon(dc as Dc, x as Number, y as Number, color as Number) as Void {
        if (mLowPower) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            drawFlameShape(dc, x, y);
            return;
        }
        dc.setColor(0x000000, Graphics.COLOR_TRANSPARENT);
        drawFlameShape(dc, x - 1, y - 1);
        drawFlameShape(dc, x + 1, y - 1);
        drawFlameShape(dc, x - 1, y + 1);
        drawFlameShape(dc, x + 1, y + 1);
        drawFlameShape(dc, x - 1, y);
        drawFlameShape(dc, x + 1, y);
        drawFlameShape(dc, x,     y - 1);
        drawFlameShape(dc, x,     y + 1);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        drawFlameShape(dc, x, y);
    }

    private function drawFlameShape(dc as Dc, x as Number, y as Number) as Void {
        dc.fillPolygon([
            [x, y - 8], [x + 5, y - 1], [x + 4, y + 4], [x - 4, y + 4], [x - 5, y - 1]
        ] as Array<Array>);
        dc.fillCircle(x, y + 2, 4);
    }

    // Battery icon: a horizontal cell with a terminal nub and a fill bar whose
    // width tracks the live charge level (0-100). A black halo behind it keeps
    // the outline legible against the moving backdrop, matching the heart icon.
    private function drawBatteryIcon(dc as Dc, x as Number, y as Number, color as Number, level as Number) as Void {
        var bw = 14;
        var bh = 9;
        var left = x - bw / 2;
        var top = y - bh / 2;

        var lvl = level;
        if (lvl < 0) { lvl = 0; }
        if (lvl > 100) { lvl = 100; }

        if (mLowPower) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(1);
            dc.drawRoundedRectangle(left, top, bw, bh, 2);
            dc.fillRectangle(left + bw, y - 2, 2, 4);
            return;
        }

        // Black halo backing (shell + nub) for legibility.
        dc.setColor(0x000000, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(left - 1, top - 1, bw + 2, bh + 2, 3);
        dc.fillRectangle(left + bw, y - 3, 4, 6);

        // Battery shell + terminal nub.
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        dc.drawRoundedRectangle(left, top, bw, bh, 2);
        dc.fillRectangle(left + bw, y - 2, 2, 4);

        // Inner fill bar proportional to the charge level.
        var innerMax = bw - 4;
        var fillW = (innerMax * lvl / 100).toNumber();
        if (fillW > 0) {
            dc.fillRectangle(left + 2, top + 2, fillW, bh - 4);
        }
    }

    // ----------------------------------------------------------- Sun times

    // Recompute today's local sunrise/sunset from the watch's last-known
    // location. Cached per day; keeps the fixed spring fallback until a real
    // location fix is available, then stops recomputing for the day.
    private function updateSunTimes() as Void {
        var info = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var doy = dayOfYear(info.year, info.month, info.day);
        if (doy == mSunDay && mSunValid) { return; }
        if (doy != mSunDay) {
            mSunDay = doy;
            mSunrise = 6.5;
            mSunset = 18.5;
            mSunValid = false;
            mSunLastTry = -10000;   // new day -> let the first frame retry immediately
        }
        // Not yet valid (no fix yet, or a degenerate sunset <= sunrise): throttle the
        // location lookup + heavy NOAA trig to once / 60s instead of every frame (#7).
        var nowSec = Time.now().value();
        if ((nowSec - mSunLastTry) < 60) { return; }
        mSunLastTry = nowSec;

        var loc = getLocationDeg();
        if (loc == null) { return; }
        var clock = (mClock != null) ? mClock : System.getClockTime();
        var offset = clock.timeZoneOffset.toFloat() / 3600.0;
        var sr = computeSunEvent(doy, loc[0], loc[1], offset, true);
        var ss = computeSunEvent(doy, loc[0], loc[1], offset, false);
        if (sr != null && ss != null && ss > sr) {
            mSunrise = sr;
            mSunset = ss;
            mSunValid = true;
        }
    }

    // Last-known location in degrees [lat, lon], or null. Prefers the activity
    // location, then the weather observation location - neither powers the GPS.
    private function getLocationDeg() as Array<Float> or Null {
        try {
            if (Toybox has :Activity) {
                var ai = Activity.getActivityInfo();
                if (ai != null && ai.currentLocation != null) {
                    var d = ai.currentLocation.toDegrees();
                    return [d[0].toFloat(), d[1].toFloat()];
                }
            }
        } catch (e) {
        }
        try {
            if (Toybox has :Weather) {
                var cc = Weather.getCurrentConditions();
                if (cc != null && cc.observationLocationPosition != null) {
                    var d = cc.observationLocationPosition.toDegrees();
                    return [d[0].toFloat(), d[1].toFloat()];
                }
            }
        } catch (e) {
        }
        return null;
    }

    // Standard sunrise/sunset algorithm (NOAA / Almanac). Returns local time in
    // hours (0-24) for the event, or null at extreme latitudes where the sun
    // does not rise/set on the given day.
    private function computeSunEvent(n as Number, lat as Float, lng as Float, offset as Float, sunrise as Boolean) as Float or Null {
        var ZENITH = 90.833;
        var D2R = Math.PI / 180.0;
        var R2D = 180.0 / Math.PI;

        var lngHour = lng / 15.0;
        var tt = sunrise ? (n + ((6.0 - lngHour) / 24.0)) : (n + ((18.0 - lngHour) / 24.0));

        var m = (0.9856 * tt) - 3.289;
        var l = m + (1.916 * Math.sin(m * D2R)) + (0.020 * Math.sin(2.0 * m * D2R)) + 282.634;
        l = normDeg(l);

        var ra = Math.atan(0.91764 * Math.tan(l * D2R)) * R2D;
        ra = normDeg(ra);
        var lQuad = (Math.floor(l / 90.0) * 90.0).toFloat();
        var raQuad = (Math.floor(ra / 90.0) * 90.0).toFloat();
        ra = ra + (lQuad - raQuad);
        ra = ra / 15.0;

        var sinDec = 0.39782 * Math.sin(l * D2R);
        var cosDec = Math.cos(Math.asin(sinDec));

        var cosH = (Math.cos(ZENITH * D2R) - (sinDec * Math.sin(lat * D2R))) / (cosDec * Math.cos(lat * D2R));
        if (cosH > 1.0 || cosH < -1.0) { return null; }

        var bigH = sunrise ? (360.0 - (Math.acos(cosH) * R2D)) : (Math.acos(cosH) * R2D);
        bigH = bigH / 15.0;

        var bigT = bigH + ra - (0.06571 * tt) - 6.622;
        var ut = normHour(bigT - lngHour);
        return normHour(ut + offset);
    }

    private function dayOfYear(year as Number, month as Number, day as Number) as Number {
        var cum = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334] as Array<Number>;
        var n = cum[month - 1] + day;
        if (month > 2 && isLeapYear(year)) { n += 1; }
        return n;
    }

    private function isLeapYear(y as Number) as Boolean {
        return (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0);
    }

    // Bounded modulo with a non-finite guard - never loops. A subtract-in-a-while
    // normalizer fed a NaN/Infinity from the sun trig would spin forever and hang
    // the face, so never normalize a float with an unbounded while loop here (#4).
    private function normDeg(a as Float) as Float {
        if (!(a > -1.0e9 && a < 1.0e9)) { return 0.0; }  // guard NaN / Infinity
        var r = a - 360.0 * Math.floor(a / 360.0);
        if (r < 0.0) { r += 360.0; }
        if (r >= 360.0) { r -= 360.0; }
        return r;
    }

    private function normHour(a as Float) as Float {
        if (!(a > -1.0e9 && a < 1.0e9)) { return 0.0; }  // guard NaN / Infinity
        var r = a - 24.0 * Math.floor(a / 24.0);
        if (r < 0.0) { r += 24.0; }
        if (r >= 24.0) { r -= 24.0; }
        return r;
    }

    // ------------------------------------------------------------ Color helpers

    function chordHalf(r as Number, dy as Number) as Number {
        var d = r * r - dy * dy;
        if (d <= 0) { return 0; }
        return Math.sqrt(d).toNumber();
    }

    // Absolute value of a Float (Toybox.Math has no abs()).
    function fabs(x as Float) as Float {
        return (x < 0.0) ? -x : x;
    }

    function lerpColor(c1 as Number, c2 as Number, t as Float) as Number {
        if (t < 0.0) { t = 0.0; }
        if (t > 1.0) { t = 1.0; }
        var r1 = (c1 >> 16) & 0xFF;
        var g1 = (c1 >> 8) & 0xFF;
        var b1 = c1 & 0xFF;
        var r2 = (c2 >> 16) & 0xFF;
        var g2 = (c2 >> 8) & 0xFF;
        var b2 = c2 & 0xFF;
        var r = (r1 + ((r2 - r1) * t)).toNumber();
        var g = (g1 + ((g2 - g1) * t)).toNumber();
        var b = (b1 + ((b2 - b1) * t)).toNumber();
        return (r << 16) | (g << 8) | b;
    }

    function scaleColor(c as Number, f as Float) as Number {
        return lerpColor(0x000000, c, f);
    }

    // Smoothly calculate spring sky colors based on hour of day. The 9 keyframes
    // run midnight -> pre-dawn -> sunrise glow -> morning -> midday -> late
    // afternoon -> sunset glow -> twilight -> midnight. When the day is "normal"
    // the keyframe HOURS are anchored to the real sunrise/sunset so dawn and the
    // rose sunset land at the true times; otherwise a fixed spring schedule is
    // used. The soft pastel color palette itself is identical in both cases.
    private function getSkyColors(hour as Number, min as Number) as Array<Number> {
        var t = hour.toFloat() + min.toFloat() / 60.0;

        var sr = mSunrise;
        var ss = mSunset;
        // Only the keyframe HOURS vary per day; the color tables are constants
        // (SKY_TOP / SKY_BOTTOM), hoisted out of the per-frame path (#3).
        var hours;
        if (sr > 1.6 && ss < 22.4 && (ss - sr) > 4.0) {
            var mid = (sr + ss) / 2.0;
            hours = [0.0, sr - 1.5, sr, sr + 1.5, mid, ss - 1.5, ss, ss + 1.5, 24.0];
        } else {
            hours = SKY_HOURS_FALLBACK;
        }

        var idx = 0;
        for (var i = 0; i < hours.size() - 1; i++) {
            if (t >= hours[i] && t < hours[i+1]) {
                idx = i;
                break;
            }
        }

        var frac = (t - hours[idx]) / (hours[idx+1] - hours[idx]);
        var cTop = lerpColor(SKY_TOP[idx], SKY_TOP[idx+1], frac);
        var cBottom = lerpColor(SKY_BOTTOM[idx], SKY_BOTTOM[idx+1], frac);

        return [cTop, cBottom] as Array<Number>;
    }

    // AMOLED sky gradient, cached in a buffered bitmap. The buffer is allocated
    // ONCE (re-allocated only if the graphics pool reclaimed it or the size
    // changed) and the gradient is repainted IN PLACE when the colors change.
    // Recreating the buffer on this hot path churns the pool and eventually OOMs,
    // forcing the slow per-frame fallback forever (#9/#12). MIP never calls this
    // (it takes the flat-fill path). Returns null -> caller renders directly.
    private function getSkyBitmap(w as Number, skyH as Number, cTop as Number, cBottom as Number) as Graphics.BufferedBitmap or Null {
        if (!(Graphics has :createBufferedBitmap)) { return null; }
        try {
            var bmp = (mSkyBufRef != null) ? mSkyBufRef.get() : null;  // null if pool reclaimed it
            if (bmp == null || w != mSkyKeyW || skyH != mSkyKeyH) {    // allocate ONCE
                var ref = Graphics.createBufferedBitmap({ :width => w, :height => skyH });
                if (ref == null) { return null; }
                mSkyBufRef = ref;
                bmp = ref.get();
                if (bmp == null) { return null; }
                mSkyKeyW = w;
                mSkyKeyH = skyH;
                mSkyKeyTop = cTop + 1;   // invalidate so the gradient repaints below
            }
            if (cTop != mSkyKeyTop || cBottom != mSkyKeyBottom) {      // repaint IN PLACE
                var bdc = bmp.getDc();
                var step = 4;
                for (var y = 0; y < skyH; y += step) {
                    var frac = y.toFloat() / skyH.toFloat();
                    var c = lerpColor(cTop, cBottom, frac);
                    bdc.setColor(c, Graphics.COLOR_TRANSPARENT);
                    bdc.fillRectangle(0, y, w, step);
                }
                mSkyKeyTop = cTop;
                mSkyKeyBottom = cBottom;
            }
            return bmp;
        } catch (e) {
            mSkyBufRef = null;
            return null;
        }
    }

    // ----------------------------------------------------------- Lifecycle

    function onHide() as Void {}

    function onExitSleep() as Void {
        mIsSleep = false;
        WatchUi.requestUpdate();
    }

    function onEnterSleep() as Void {
        mIsSleep = true;
        mLastMin = -1;
        WatchUi.requestUpdate();
    }

    private function getWeatherString() as String or Null {
        try {
            if (Toybox has :Weather) {
                var conditions = Weather.getCurrentConditions();
                if (conditions != null && conditions.temperature != null) {
                    var temp = conditions.temperature;
                    var settings = (mSettings != null) ? mSettings : System.getDeviceSettings();
                    var isImperial = (settings has :temperatureUnits) && (settings.temperatureUnits != System.UNIT_METRIC);
                    if (isImperial) {
                        temp = (temp * 9.0 / 5.0 + 32.0).toNumber();
                        return temp.format("%d") + "°F";
                    } else {
                        return temp.format("%d") + "°C";
                    }
                }
            }
        } catch (e) {
            // fall through
        }
        return null;
    }

    private function drawTextWithOutline(dc as Dc, x as Number, y as Number, font as Graphics.FontType, text as String, justify as Number, textColor as Number) as Void {
        if (mLowPower) {
            dc.setColor(textColor, Graphics.COLOR_TRANSPARENT);
            dc.drawText(x, y, font, text, justify);
            return;
        }
        // Outline pass count scales with adaptive quality (#13): 8 / 4 / 2 / 0.
        // Text is one of the heaviest per-frame costs, so this sheds first.
        dc.setColor(0x000000, Graphics.COLOR_TRANSPARENT);
        if (mQuality >= 3) {
            dc.drawText(x - 1, y - 1, font, text, justify);
            dc.drawText(x + 1, y - 1, font, text, justify);
            dc.drawText(x - 1, y + 1, font, text, justify);
            dc.drawText(x + 1, y + 1, font, text, justify);
            dc.drawText(x - 1, y,     font, text, justify);
            dc.drawText(x + 1, y,     font, text, justify);
            dc.drawText(x,     y - 1, font, text, justify);
            dc.drawText(x,     y + 1, font, text, justify);
        } else if (mQuality == 2) {
            dc.drawText(x - 1, y,     font, text, justify);
            dc.drawText(x + 1, y,     font, text, justify);
            dc.drawText(x,     y - 1, font, text, justify);
            dc.drawText(x,     y + 1, font, text, justify);
        } else if (mQuality == 1) {
            dc.drawText(x - 1, y,     font, text, justify);
            dc.drawText(x + 1, y,     font, text, justify);
        }
        dc.setColor(textColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, text, justify);
    }

    private function drawHeartIcon(dc as Dc, x as Number, y as Number, color as Number) as Void {
        if (mLowPower) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            drawHeartShape(dc, x, y);
            return;
        }
        dc.setColor(0x000000, Graphics.COLOR_TRANSPARENT);
        drawHeartShape(dc, x - 1, y - 1);
        drawHeartShape(dc, x + 1, y - 1);
        drawHeartShape(dc, x - 1, y + 1);
        drawHeartShape(dc, x + 1, y + 1);
        drawHeartShape(dc, x - 1, y);
        drawHeartShape(dc, x + 1, y);
        drawHeartShape(dc, x,     y - 1);
        drawHeartShape(dc, x,     y + 1);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        drawHeartShape(dc, x, y);
    }

    private function drawHeartShape(dc as Dc, x as Number, y as Number) as Void {
        dc.fillCircle(x - 4, y - 3, 4);
        dc.fillCircle(x + 4, y - 3, 4);
        dc.fillPolygon([[x - 8, y - 3], [x + 8, y - 3], [x, y + 7]] as Array<Array>);
    }

    // Low-power partial update, called up to once per second in sleep mode under a
    // strict execution-time/power budget. Blowing that budget repeatedly makes the
    // system disable partial updates -> the face appears frozen in always-on (#1).
    function onPartialUpdate(dc as Dc) as Void {
        var min = System.getClockTime().min;
        if (min == mLastMin) { return; }
        mLastMin = min;

        var settings = System.getDeviceSettings();
        var hasBurnIn = (settings has :requiresBurnInProtection) && settings.requiresBurnInProtection;
        var aod = hasBurnIn && mIsSleep;
        if (!aod || !(dc has :setClip)) {
            // MIP / no-clip devices: the sleep frame is the FULL colour scene, and
            // they also fire onPartialUpdate - a clipped clear would paint a black
            // band across the middle every minute. Keep the original behaviour (#8).
            onUpdate(dc);
            return;
        }

        // AMOLED always-on: redraw ONLY the central time/date band. Clipping bounds
        // the clear + redraw to a small rectangle instead of the whole display (#1).
        mSettings = settings;
        var clock = System.getClockTime();
        mClock = clock;
        mLowPower = true;

        var shift = computeBurnInShift();
        var dx = shift[0];
        var dy = shift[1];
        var cx = mCenterX + dx;
        var cy = mCenterY + dy;

        var clipY = (mHeight * 0.30).toNumber();
        var clipH = (mHeight * 0.34).toNumber();
        dc.setClip(0, clipY, mWidth, clipH);

        dc.setColor(BG_COLOR, BG_COLOR);
        dc.clear();
        drawTime(dc, cx, cy - (mHeight * 0.05).toNumber());
        if (mShowDate) {
            drawDate(dc, cx, cy + (mHeight * 0.06).toNumber());
        }

        if (dc has :clearClip) { dc.clearClip(); }
    }
}
