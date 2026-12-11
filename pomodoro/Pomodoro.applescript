-- Pomodoro: a menu bar focus timer, written in AppleScript.
-- Focus for 25 minutes, take a 5-minute break; every 4th break is a 15-minute one.
-- The countdown shows in the menu bar. Click it to start, pause, skip or change settings.
-- Install with install.sh (it builds Pomodoro.app from this file).

use AppleScript version "2.4"
use framework "Foundation"
use framework "AppKit"
use scripting additions

global statusItem, phase, endTime, pausedLeft, isRunning, isPaused
global focusLen, shortLen, longLen, longEvery, soundOn
global doneToday, todayKey, cycleCount

on run
	set prefs to current application's NSUserDefaults's standardUserDefaults()
	set focusLen to my prefInt("focusLen", 25)
	set shortLen to my prefInt("shortLen", 5)
	set longLen to my prefInt("longLen", 15)
	set longEvery to my prefInt("longEvery", 4)
	set soundOn to true
	if (prefs's objectForKey:"soundOn") is not missing value then set soundOn to (prefs's boolForKey:"soundOn") as boolean

	-- Today's count survives restarts, and starts again from 0 each day
	set todayKey to my todayString()
	set doneToday to 0
	if ((prefs's stringForKey:"countDay") as text) is todayKey then set doneToday to (prefs's integerForKey:"countToday") as integer
	set cycleCount to doneToday

	set phase to "idle"
	set isRunning to false
	set isPaused to false
	set pausedLeft to 0
	set endTime to 0

	set statusItem to current application's NSStatusBar's systemStatusBar()'s statusItemWithLength:(current application's NSVariableStatusItemLength)
	statusItem's button()'s setFont:(current application's NSFont's monospacedDigitSystemFontOfSize:13 weight:0)
	my updateTitle()
	my buildMenu()
end run

-- Ticks once a second
on idle
	if isRunning and not isPaused then
		if my secsLeft() <= 0 then
			my finishPhase()
		else
			my updateTitle()
		end if
	end if
	return 1
end idle

on quit
	continue quit
end quit

-- ================= Timer =================

on startPhase(newPhase)
	set phase to newPhase
	set endTime to (my nowSecs()) + (my phaseLen(newPhase)) * 60
	set isRunning to true
	set isPaused to false
	my updateTitle()
	my buildMenu()
end startPhase

on finishPhase()
	set finished to phase
	set isRunning to false
	set isPaused to false
	set phase to "idle"
	my updateTitle()
	my buildMenu()
	if soundOn then (current application's NSSound's soundNamed:"Glass")'s play()

	if finished is "focus" then
		-- count it (starting over if it's a new day)
		if my todayString() is not todayKey then
			set todayKey to my todayString()
			set doneToday to 0
			set cycleCount to 0
		end if
		set doneToday to doneToday + 1
		set cycleCount to cycleCount + 1
		my saveCount()
		my buildMenu()
		if (cycleCount mod longEvery) = 0 then
			set nextPhase to "long"
		else
			set nextPhase to "short"
		end if
		display notification "That's " & doneToday & " today. Time for a break." with title "Focus session done"
		set msg to "Focus session done! That's " & doneToday & " today." & return & return & "Take a " & (my phaseLen(nextPhase)) & "-minute break?"
		set choice to my askChoice(msg, {"Stop", "Skip Break", "Start Break"})
		if choice is "Start Break" then
			my startPhase(nextPhase)
		else if choice is "Skip Break" then
			my startPhase("focus")
		end if
	else
		display notification "Ready for the next focus session?" with title "Break's over"
		set choice to my askChoice("Break's over. Ready to focus for " & focusLen & " minutes?", {"Stop", "Start Focus"})
		if choice is "Start Focus" then my startPhase("focus")
	end if
end finishPhase

on secsLeft()
	if isPaused then return pausedLeft
	return round (endTime - (my nowSecs())) rounding up
end secsLeft

on phaseLen(p)
	if p is "focus" then return focusLen
	if p is "short" then return shortLen
	if p is "long" then return longLen
	return 0
end phaseLen

on phaseName(p)
	if p is "focus" then return "Focus"
	if p is "short" then return "Short break"
	if p is "long" then return "Long break"
	return "Ready"
end phaseName

-- ================= Menu bar =================

on updateTitle()
	set btn to statusItem's button()
	if isRunning then
		if phase is "focus" then
			set symbolName to "brain.head.profile"
		else
			set symbolName to "cup.and.saucer"
		end if
		set t to " " & my clockText(my secsLeft())
		if isPaused then set t to t & " (paused)"
	else
		set symbolName to "timer"
		set t to ""
	end if
	set img to current application's NSImage's imageWithSystemSymbolName:symbolName accessibilityDescription:"Pomodoro"
	img's setTemplate:true
	btn's setImage:img
	btn's setImagePosition:2 -- image left of the text
	btn's setTitle:t
end updateTitle

on buildMenu()
	set theMenu to current application's NSMenu's alloc()'s initWithTitle:"Pomodoro"
	theMenu's setAutoenablesItems:false

	if isRunning then
		set statusText to my phaseName(phase)
		if isPaused then set statusText to statusText & " (paused)"
		my addLabel(theMenu, statusText)
	else
		my addLabel(theMenu, "Ready")
	end if
	my addLabel(theMenu, "Today: " & doneToday & " focus session(s)")
	theMenu's addItem:(current application's NSMenuItem's separatorItem())

	if isRunning then
		if isPaused then
			my addAction(theMenu, "Resume", "resumeTimer:", "p")
		else
			my addAction(theMenu, "Pause", "pauseTimer:", "p")
		end if
		my addAction(theMenu, "Skip to Next", "skipPhase:", "")
		my addAction(theMenu, "Stop", "stopTimer:", ".")
		theMenu's addItem:(current application's NSMenuItem's separatorItem())
	end if
	my addAction(theMenu, "Start Focus (" & focusLen & " min)", "startFocus:", "f")
	my addAction(theMenu, "Short Break (" & shortLen & " min)", "startShort:", "")
	my addAction(theMenu, "Long Break (" & longLen & " min)", "startLong:", "")
	theMenu's addItem:(current application's NSMenuItem's separatorItem())

	set mi to my addAction(theMenu, "Play Sound", "toggleSound:", "")
	if soundOn then mi's setState:1
	my addAction(theMenu, "Change Times...", "changeTimes:", ",")
	my addAction(theMenu, "Reset Today's Count", "resetCount:", "")
	theMenu's addItem:(current application's NSMenuItem's separatorItem())
	my addAction(theMenu, "Quit Pomodoro", "quitApp:", "q")
	statusItem's setMenu:theMenu
end buildMenu

on addAction(theMenu, theTitle, theSel, theKey)
	set mi to (theMenu's addItemWithTitle:theTitle action:theSel keyEquivalent:theKey)
	mi's setTarget:me
	return mi
end addAction

on addLabel(theMenu, theTitle)
	set mi to (theMenu's addItemWithTitle:theTitle action:(missing value) keyEquivalent:"")
	mi's setEnabled:false
end addLabel

-- ================= Menu actions =================

on startFocus:sender
	my startPhase("focus")
end startFocus:

on startShort:sender
	my startPhase("short")
end startShort:

on startLong:sender
	my startPhase("long")
end startLong:

on pauseTimer:sender
	set pausedLeft to my secsLeft()
	set isPaused to true
	my updateTitle()
	my buildMenu()
end pauseTimer:

on resumeTimer:sender
	set endTime to (my nowSecs()) + pausedLeft
	set isPaused to false
	my updateTitle()
	my buildMenu()
end resumeTimer:

-- Ends the current session early and moves on (a skipped focus session isn't counted)
on skipPhase:sender
	if phase is "focus" then
		if ((cycleCount + 1) mod longEvery) = 0 then
			my startPhase("long")
		else
			my startPhase("short")
		end if
	else
		my startPhase("focus")
	end if
end skipPhase:

on stopTimer:sender
	set isRunning to false
	set isPaused to false
	set phase to "idle"
	my updateTitle()
	my buildMenu()
end stopTimer:

on toggleSound:sender
	set soundOn to not soundOn
	current application's NSUserDefaults's standardUserDefaults()'s setBool:soundOn forKey:"soundOn"
	my buildMenu()
end toggleSound:

on changeTimes:sender
	set prevApp to my bringForward()
	set n to my askNumber("Focus length, in minutes:", focusLen)
	if n is not missing value then set focusLen to n
	set n to my askNumber("Short break, in minutes:", shortLen)
	if n is not missing value then set shortLen to n
	set n to my askNumber("Long break, in minutes:", longLen)
	if n is not missing value then set longLen to n
	set n to my askNumber("Take a long break after how many focus sessions?", longEvery)
	if n is not missing value then set longEvery to n
	set prefs to current application's NSUserDefaults's standardUserDefaults()
	prefs's setInteger:focusLen forKey:"focusLen"
	prefs's setInteger:shortLen forKey:"shortLen"
	prefs's setInteger:longLen forKey:"longLen"
	prefs's setInteger:longEvery forKey:"longEvery"
	my buildMenu()
	my giveBack(prevApp)
end changeTimes:

on resetCount:sender
	set doneToday to 0
	set cycleCount to 0
	my saveCount()
	my buildMenu()
end resetCount:

on quitApp:sender
	tell me to quit
end quitApp:

-- ================= Helpers =================

-- Shows a dialog in front of other windows, then hands focus back to the app you were in
on askChoice(msg, theButtons)
	set prevApp to my bringForward()
	try
		set d to display dialog msg with title "Pomodoro" buttons theButtons default button (count of theButtons) giving up after 120
		set b to button returned of d
		if gave up of d then set b to ""
	on error
		set b to ""
	end try
	my giveBack(prevApp)
	return b
end askChoice

-- Returns a whole number from 1 to 240, or missing value to keep the old one
on askNumber(thePrompt, currentValue)
	try
		set t to text returned of (display dialog thePrompt default answer (currentValue as text) with title "Pomodoro" buttons {"Keep", "Set"} default button "Set" cancel button "Keep")
		set n to t as integer
		if n >= 1 and n <= 240 then return n
	end try
	return missing value
end askNumber

on bringForward()
	set prevApp to current application's NSWorkspace's sharedWorkspace()'s frontmostApplication()
	current application's NSApplication's sharedApplication()'s activateIgnoringOtherApps:true
	return prevApp
end bringForward

on giveBack(prevApp)
	try
		if prevApp is not missing value then prevApp's activateWithOptions:0
	end try
	return true
end giveBack

on prefInt(theKey, fallback)
	set v to (current application's NSUserDefaults's standardUserDefaults()'s integerForKey:theKey) as integer
	if v < 1 then return fallback
	return v
end prefInt

on saveCount()
	set prefs to current application's NSUserDefaults's standardUserDefaults()
	prefs's setInteger:doneToday forKey:"countToday"
	prefs's setObject:todayKey forKey:"countDay"
end saveCount

on nowSecs()
	return (current application's NSDate's |date|()'s timeIntervalSince1970()) as real
end nowSecs

on todayString()
	return do shell script "date +%F"
end todayString

-- 754 -> "12:34"
on clockText(s)
	if s < 0 then set s to 0
	set mm to s div 60
	set ss to s mod 60
	return (mm as text) & ":" & (text -2 thru -1 of ("0" & (ss as text)))
end clockText
