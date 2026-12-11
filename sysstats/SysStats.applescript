-- SysStats: live system usage in the menu bar, plus a small floating desktop widget.
-- Shows CPU, memory, GPU, swap, network speed, free disk space, battery and the busiest apps.
-- Install with install.sh (it builds SysStats.app and adds its two helper scripts).

use AppleScript version "2.4"
use framework "Foundation"
use framework "AppKit"
use scripting additions

global statusItem, statsScript, topScript, topTask, topPipe
global cpuPct, memPct, memText, gpuPct, swapText, swapMB, netText, diskText, diskFreePct, battText, topLines
global cpuStat, memStat, gpuStat, swapStat, diskStat
global lastNetIn, lastNetOut, lastNetTime
global panel, cpuBar, memBar, gpuBar, cpuVal, memVal, gpuVal, infoLabel
global titleLabel, cpuStatLabel, memStatLabel, gpuStatLabel, swapLabel, diskLabel
global showWidget, widgetOnTop

on run
	set prefs to current application's NSUserDefaults's standardUserDefaults()
	set showWidget to true
	if (prefs's objectForKey:"showWidget") is not missing value then set showWidget to (prefs's boolForKey:"showWidget") as boolean
	set widgetOnTop to (prefs's boolForKey:"widgetOnTop") as boolean

	set resDir to (POSIX path of (path to me)) & "Contents/Resources/"
	set statsScript to resDir & "stats.sh"
	set topScript to resDir & "top.sh"

	set cpuPct to 0
	set memPct to 0
	set memText to ""
	set gpuPct to 0
	set swapText to "--"
	set swapMB to 0
	set netText to "--"
	set diskText to "--"
	set diskFreePct to 100
	set battText to ""
	set topLines to {}
	set lastNetIn to -1
	set lastNetOut to -1
	set lastNetTime to 0
	set topTask to missing value
	set panel to missing value

	set statusItem to current application's NSStatusBar's systemStatusBar()'s statusItemWithLength:(current application's NSVariableStatusItemLength)
	statusItem's button()'s setFont:(current application's NSFont's monospacedDigitSystemFontOfSize:12 weight:0)

	if showWidget then my buildWidget()
	my refresh()
end run

-- Refreshes every 2 seconds
on idle
	my refresh()
	return 2
end idle

on quit
	continue quit
end quit

-- ================= Collecting the numbers =================

on refresh()
	try
		my readFastStats()
	end try
	try
		my checkTop()
	end try
	set cpuStat to my rateLevel(cpuPct, {30, 60, 80, 90})
	set memStat to my rateLevel(memPct, {60, 75, 85, 92})
	set gpuStat to my rateLevel(gpuPct, {30, 60, 80, 90})
	set swapStat to my rateLevel(swapMB, {512, 2048, 4096, 8192})
	set diskStat to my rateLevel(100 - diskFreePct, {60, 75, 85, 92}) -- rated on how full the disk is
	try
		set btn to statusItem's button()
		btn's setTitle:(" CPU " & cpuPct & "%  MEM " & memPct & "%")
		btn's setImage:(my dotImage(my overallStat()))
		btn's setImagePosition:2 -- dot left of the text
	end try
	try
		my updateWidget()
	end try
	try
		my buildMenu()
	end try
end refresh

-- Memory, swap, GPU, network, disk and battery: quick to read, so done every refresh
on readFastStats()
	set outText to do shell script "/bin/sh " & quoted form of statsScript
	repeat with ln in paragraphs of outText
		set ln to contents of ln
		if ln starts with "mem=" then
			set parts to my splitText(text 5 thru -1 of ln, "|")
			set memPct to (item 1 of parts) as integer
			set memText to (item 2 of parts) & " of " & (item 3 of parts) & " GB"
		else if ln starts with "swap=" then
			set parts to my splitText(text 6 thru -1 of ln, "|")
			set swapText to (item 1 of parts) & " GB"
			set swapMB to (item 2 of parts) as integer
		else if ln starts with "gpu=" then
			set gpuPct to (text 5 thru -1 of ln) as integer
		else if ln starts with "net=" then
			set parts to my splitText(text 5 thru -1 of ln, "|")
			set netIn to (item 1 of parts) as real
			set netOut to (item 2 of parts) as real
			set nowT to my nowSecs()
			if lastNetIn >= 0 and nowT > lastNetTime then
				set dt to nowT - lastNetTime
				set netText to "Down " & my rateText((netIn - lastNetIn) / dt) & "   Up " & my rateText((netOut - lastNetOut) / dt)
			end if
			set lastNetIn to netIn
			set lastNetOut to netOut
			set lastNetTime to nowT
		else if ln starts with "disk=" then
			set parts to my splitText(text 6 thru -1 of ln, "|")
			set diskText to (item 1 of parts) & " of " & (item 2 of parts) & " GB free"
			set diskFreePct to (item 3 of parts) as integer
		else if ln starts with "batt=" then
			set battText to my replaceText(text 6 thru -1 of ln, ";", ",")
		end if
	end repeat
end readFastStats

-- CPU and busiest apps come from `top`, which needs a second to measure.
-- It runs in the background and its result is picked up on the next refresh,
-- so the menu bar never freezes while it measures.
on checkTop()
	if topTask is not missing value then
		if (topTask's isRunning()) as boolean then return
		set theData to topPipe's fileHandleForReading()'s readDataToEndOfFile()
		set outText to ((current application's NSString's alloc()'s initWithData:theData encoding:4) as text)
		set newTop to {}
		set firstLine to true
		repeat with ln in paragraphs of outText
			set ln to contents of ln
			if ln is not "" then
				if firstLine then
					set cpuPct to ln as integer
					set firstLine to false
				else
					set parts to my splitText(ln, "|")
					if (count of parts) >= 3 then set end of newTop to {(item 3 of parts), (item 2 of parts)}
				end if
			end if
		end repeat
		set topLines to newTop
		set topTask to missing value
	end if
	set topTask to current application's NSTask's new()
	topTask's setExecutableURL:(current application's NSURL's fileURLWithPath:"/bin/sh")
	topTask's setArguments:{topScript}
	set topPipe to current application's NSPipe's pipe()
	topTask's setStandardOutput:topPipe
	topTask's setStandardError:(current application's NSFileHandle's fileHandleWithNullDevice())
	topTask's launchAndReturnError:(missing value)
end checkTop

-- ================= Menu =================

on buildMenu()
	set theMenu to current application's NSMenu's alloc()'s initWithTitle:"SysStats"
	theMenu's setAutoenablesItems:false
	my addRated(theMenu, "Overall       ", "", my overallStat())
	theMenu's addItem:(current application's NSMenuItem's separatorItem())
	my addRated(theMenu, "CPU            " & cpuPct & "%", "", cpuStat)
	my addRated(theMenu, "Memory      " & memPct & "%", "  (" & memText & ")", memStat)
	my addRated(theMenu, "GPU            " & gpuPct & "%", "", gpuStat)
	my addRated(theMenu, "Swap          " & swapText, "", swapStat)
	my addRated(theMenu, "Disk           " & diskText, "", diskStat)
	my addLabel(theMenu, "Network     " & netText)
	if battText is not "" then my addLabel(theMenu, "Battery       " & battText)
	theMenu's addItem:(current application's NSMenuItem's separatorItem())
	my addLabel(theMenu, "Busiest apps (CPU)")
	repeat with t in topLines
		my addLabel(theMenu, "   " & (item 1 of t) & "   " & (item 2 of t) & "%")
	end repeat
	theMenu's addItem:(current application's NSMenuItem's separatorItem())
	set mi to my addAction(theMenu, "Show Desktop Widget", "toggleWidget:", "w")
	if showWidget then mi's setState:1
	set mi to my addAction(theMenu, "Keep Widget on Top of Windows", "toggleOnTop:", "")
	if widgetOnTop then mi's setState:1
	my addAction(theMenu, "What Do the Ratings Mean?", "explainRatings:", "")
	my addAction(theMenu, "Open Activity Monitor", "openActivityMonitor:", "a")
	theMenu's addItem:(current application's NSMenuItem's separatorItem())
	my addAction(theMenu, "Quit SysStats", "quitApp:", "q")
	statusItem's setMenu:theMenu
end buildMenu

-- "CPU   23%   Good" with the rating in its colour
on addRated(theMenu, mainText, extraText, lvl)
	set menuFont to current application's NSFont's monospacedDigitSystemFontOfSize:13 weight:0
	set str to current application's NSMutableAttributedString's alloc()'s initWithString:(mainText & "   ") attributes:{NSFont:menuFont, NSColor:(current application's NSColor's labelColor())}
	str's appendAttributedString:(current application's NSAttributedString's alloc()'s initWithString:(my statName(lvl)) attributes:{NSFont:(current application's NSFont's systemFontOfSize:13 weight:0.4), NSColor:(my statColor(lvl))})
	if extraText is not "" then str's appendAttributedString:(current application's NSAttributedString's alloc()'s initWithString:extraText attributes:{NSFont:menuFont, NSColor:(current application's NSColor's secondaryLabelColor())})
	set mi to (theMenu's addItemWithTitle:mainText action:(missing value) keyEquivalent:"")
	mi's setEnabled:false
	mi's setAttributedTitle:str
end addRated

on addAction(theMenu, theTitle, theSel, theKey)
	set mi to (theMenu's addItemWithTitle:theTitle action:theSel keyEquivalent:theKey)
	mi's setTarget:me
	return mi
end addAction

on addLabel(theMenu, theTitle)
	set mi to (theMenu's addItemWithTitle:theTitle action:(missing value) keyEquivalent:"")
	mi's setEnabled:false
	mi's setAttributedTitle:(current application's NSAttributedString's alloc()'s initWithString:theTitle attributes:{NSFont:(current application's NSFont's monospacedDigitSystemFontOfSize:13 weight:0), NSColor:(current application's NSColor's labelColor())})
end addLabel

on toggleWidget:sender
	set showWidget to not showWidget
	current application's NSUserDefaults's standardUserDefaults()'s setBool:showWidget forKey:"showWidget"
	if showWidget then
		if panel is missing value then my buildWidget()
		panel's orderFrontRegardless()
		my updateWidget()
	else
		if panel is not missing value then panel's orderOut:(missing value)
	end if
	my buildMenu()
end toggleWidget:

on toggleOnTop:sender
	set widgetOnTop to not widgetOnTop
	current application's NSUserDefaults's standardUserDefaults()'s setBool:widgetOnTop forKey:"widgetOnTop"
	my applyLevel()
	my buildMenu()
end toggleOnTop:

on explainRatings:sender
	set prevApp to current application's NSWorkspace's sharedWorkspace()'s frontmostApplication()
	current application's NSApplication's sharedApplication()'s activateIgnoringOtherApps:true
	set msg to "Each reading is rated Excellent, Good, Fair, Poor or Critical:" & return & return
	set msg to msg & "CPU / GPU busy:  under 30% / 60% / 80% / 90% / above" & return
	set msg to msg & "Memory used:  under 60% / 75% / 85% / 92% / above" & return
	set msg to msg & "Swap used:  under 0.5 / 2 / 4 / 8 GB / above" & return
	set msg to msg & "Disk full:  under 60% / 75% / 85% / 92% / above" & return & return
	set msg to msg & "Overall is the worst of these. Short CPU spikes are normal; worry when Poor or Critical lasts for minutes."
	display dialog msg with title "SysStats ratings" buttons {"OK"} default button 1
	try
		prevApp's activateWithOptions:0
	end try
end explainRatings:

on openActivityMonitor:sender
	do shell script "open -a 'Activity Monitor'"
end openActivityMonitor:

on quitApp:sender
	tell me to quit
end quitApp:

-- ================= Desktop widget =================

on buildWidget()
	set w to 300
	set h to 250
	set panel to current application's NSPanel's alloc()'s initWithContentRect:{{60, 400}, {w, h}} styleMask:128 backing:2 defer:false -- 128 = doesn't steal focus
	panel's setFrameUsingName:"SysStatsWidget" -- put it back where you last left it
	panel's setFrameAutosaveName:"SysStatsWidget" -- and remember where you drag it
	panel's setContentSize:{w, h}
	panel's setOpaque:false
	panel's setBackgroundColor:(current application's NSColor's clearColor())
	panel's setHasShadow:true
	panel's setMovableByWindowBackground:true -- drag it from anywhere
	panel's setCollectionBehavior:17 -- on every desktop Space, stays put in Mission Control
	panel's setHidesOnDeactivate:false
	panel's setReleasedWhenClosed:false
	panel's setAppearance:(current application's NSAppearance's appearanceNamed:"NSAppearanceNameDarkAqua")
	my applyLevel()
	
	set fx to current application's NSVisualEffectView's alloc()'s initWithFrame:{{0, 0}, {w, h}}
	fx's setMaterial:13 -- HUD style
	fx's setBlendingMode:0
	fx's setState:1
	fx's setWantsLayer:true
	fx's layer()'s setCornerRadius:14
	fx's layer()'s setMasksToBounds:true
	panel's setContentView:fx
	
	set titleLabel to current application's NSTextField's labelWithString:"System"
	titleLabel's setFont:(current application's NSFont's boldSystemFontOfSize:13)
	titleLabel's setFrame:{{14, h - 30}, {w - 28, 18}}
	fx's addSubview:titleLabel
	
	set {cpuBar, cpuVal, cpuStatLabel} to my addBarRow(fx, "CPU", h - 56)
	set {memBar, memVal, memStatLabel} to my addBarRow(fx, "MEM", h - 78)
	set {gpuBar, gpuVal, gpuStatLabel} to my addBarRow(fx, "GPU", h - 100)
	set swapLabel to my addLineRow(fx, h - 124)
	set diskLabel to my addLineRow(fx, h - 142)
	
	set infoLabel to current application's NSTextField's labelWithString:""
	infoLabel's setFont:(current application's NSFont's monospacedDigitSystemFontOfSize:11 weight:0)
	infoLabel's setTextColor:(current application's NSColor's secondaryLabelColor())
	infoLabel's setMaximumNumberOfLines:0
	infoLabel's setFrame:{{14, 8}, {w - 28, h - 156}}
	fx's addSubview:infoLabel
	
	panel's orderFrontRegardless()
end buildWidget

-- "CPU [=======     ] 45%  Good"; returns {bar, value label, rating label}
on addBarRow(fx, labelText, y)
	set lbl to current application's NSTextField's labelWithString:labelText
	lbl's setFont:(current application's NSFont's systemFontOfSize:11 weight:0.3)
	lbl's setFrame:{{14, y}, {36, 16}}
	fx's addSubview:lbl
	set bar to current application's NSLevelIndicator's alloc()'s initWithFrame:{{52, y + 1}, {120, 14}}
	bar's setLevelIndicatorStyle:1 -- continuous bar
	bar's setMinValue:0
	bar's setMaxValue:100
	bar's setWarningValue:75 -- turns yellow
	bar's setCriticalValue:90 -- turns red
	fx's addSubview:bar
	set val to current application's NSTextField's labelWithString:"--"
	val's setFont:(current application's NSFont's monospacedDigitSystemFontOfSize:11 weight:0)
	val's setAlignment:2 -- right
	val's setFrame:{{174, y}, {40, 16}}
	fx's addSubview:val
	set stat to current application's NSTextField's labelWithString:""
	stat's setFont:(current application's NSFont's systemFontOfSize:11 weight:0.4)
	stat's setFrame:{{222, y}, {70, 16}}
	fx's addSubview:stat
	return {bar, val, stat}
end addBarRow

-- A one-line label for swap / disk, shown with its rating in colour
on addLineRow(fx, y)
	set lbl to current application's NSTextField's labelWithString:""
	lbl's setFrame:{{14, y}, {280, 16}}
	fx's addSubview:lbl
	return lbl
end addLineRow

on updateWidget()
	if panel is missing value or not showWidget then return
	set overall to my overallStat()
	titleLabel's setAttributedStringValue:(my ratedText("System  ", "", overall, 13, true))
	my setBar(cpuBar, cpuVal, cpuStatLabel, cpuPct, cpuStat)
	my setBar(memBar, memVal, memStatLabel, memPct, memStat)
	my setBar(gpuBar, gpuVal, gpuStatLabel, gpuPct, gpuStat)
	swapLabel's setAttributedStringValue:(my ratedText("Swap  " & swapText & "   ", "", swapStat, 11, false))
	diskLabel's setAttributedStringValue:(my ratedText("Disk  " & diskText & "   ", "", diskStat, 11, false))
	set t to "Memory  " & memText & return & netText
	if battText is not "" then set t to t & return & "Battery " & battText
	if topLines is not {} then
		set t to t & return & return & "Busiest:"
		set k to 0
		repeat with p in topLines
			set k to k + 1
			if k > 3 then exit repeat
			set t to t & return & "  " & (item 1 of p) & "  " & (item 2 of p) & "%"
		end repeat
	end if
	infoLabel's setStringValue:t
end updateWidget

on setBar(bar, val, stat, pct, lvl)
	bar's setDoubleValue:pct
	val's setStringValue:((pct as text) & "%")
	stat's setStringValue:(my statName(lvl))
	stat's setTextColor:(my statColor(lvl))
end setBar

-- Text followed by its rating in colour
on ratedText(mainText, extraText, lvl, fontSize, isBold)
	if isBold then
		set f to current application's NSFont's boldSystemFontOfSize:fontSize
	else
		set f to current application's NSFont's monospacedDigitSystemFontOfSize:fontSize weight:0
	end if
	set str to current application's NSMutableAttributedString's alloc()'s initWithString:mainText attributes:{NSFont:f, NSColor:(current application's NSColor's labelColor())}
	str's appendAttributedString:(current application's NSAttributedString's alloc()'s initWithString:(my statName(lvl)) attributes:{NSFont:(current application's NSFont's systemFontOfSize:fontSize weight:0.4), NSColor:(my statColor(lvl))})
	return str
end ratedText

-- On top of all windows, or just above the desktop (behind your windows, like a widget)
on applyLevel()
	if panel is missing value then return
	if widgetOnTop then
		panel's setLevel:3
	else
		panel's setLevel:-1
	end if
end applyLevel

-- ================= Ratings =================
-- 1 Excellent, 2 Good, 3 Fair, 4 Poor, 5 Critical

-- limits = the values where Excellent becomes Good, Good becomes Fair, and so on
on rateLevel(v, limits)
	repeat with k from 1 to 4
		if v < (item k of limits) then return k
	end repeat
	return 5
end rateLevel

on overallStat()
	set worst to cpuStat
	repeat with x in {memStat, gpuStat, swapStat, diskStat}
		if (contents of x) > worst then set worst to contents of x
	end repeat
	return worst
end overallStat

on statName(lvl)
	return item lvl of {"Excellent", "Good", "Fair", "Poor", "Critical"}
end statName

on statColor(lvl)
	set c to current application's NSColor
	if lvl = 1 then return c's systemGreenColor()
	if lvl = 2 then return c's systemMintColor()
	if lvl = 3 then return c's systemYellowColor()
	if lvl = 4 then return c's systemOrangeColor()
	return c's systemRedColor()
end statColor

-- A small coloured dot for the menu bar
on dotImage(lvl)
	set img to current application's NSImage's imageWithSystemSymbolName:"circle.fill" accessibilityDescription:(my statName(lvl))
	set conf to current application's NSImageSymbolConfiguration's configurationWithPointSize:8 weight:0
	set conf to conf's configurationByApplyingConfiguration:(current application's NSImageSymbolConfiguration's configurationWithPaletteColors:{my statColor(lvl)})
	set img to img's imageWithSymbolConfiguration:conf
	img's setTemplate:false
	return img
end dotImage

-- ================= Helpers =================

on rateText(bps)
	if bps < 0 then set bps to 0
	if bps < 1024 then return ((round bps) as text) & " B/s"
	if bps < 1048576 then return ((round (bps / 1024)) as text) & " KB/s"
	return (((round (bps / 1048576 * 10)) / 10) as text) & " MB/s"
end rateText

on nowSecs()
	return (current application's NSDate's |date|()'s timeIntervalSince1970()) as real
end nowSecs

on splitText(t, delim)
	set oldTID to AppleScript's text item delimiters
	set AppleScript's text item delimiters to delim
	set parts to text items of t
	set AppleScript's text item delimiters to oldTID
	return parts
end splitText

on replaceText(t, a, b)
	set parts to my splitText(t, a)
	set oldTID to AppleScript's text item delimiters
	set AppleScript's text item delimiters to b
	set t to parts as text
	set AppleScript's text item delimiters to oldTID
	return t
end replaceText
