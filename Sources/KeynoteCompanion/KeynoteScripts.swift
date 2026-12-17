import KeynoteCompanionCore

/// AppleScript for Keynote. Slide numbers and the count leave out skipped slides, as Keynote does.
enum KeynoteScripts {
    private static let tell = "tell application id \"\(PresentationApp.keynote.bundleID)\""

    static let read = """
        \(tell)
        	set isPlaying to playing
        	if (count of documents) is 0 then return {isPlaying, "", 0, 0, ""}
        	set d to front document
        	set docName to name of d
        	set slideTotal to count of (slides of d whose skipped is false)
        	try
        		set s to current slide of d
        		set n to slide number of s
        		set nt to (presenter notes of s) as text
        	on error
        		set n to 0
        		set nt to ""
        	end try
        	return {isPlaying, docName, n, slideTotal, nt}
        end tell
        """

    /// Brings the playing slideshow to `dest`, the `n`th shown slide of `d`, with its builds working.
    ///
    /// Setting the current slide moves a running slideshow (`start ... from` does not: Keynote
    /// answers "Document is already playing"), but builds that should start by themselves after the
    /// transition then never do. They only start when the slide is reached with `show next`. So this
    /// jumps, goes back one slide, which arrives with all its builds done, and comes forward again.
    ///
    /// Coming forward plays the transition of the slide before. It has to finish: Keynote reports the
    /// old slide until then, and jumping again to cut it short stops the builds. The first slide has
    /// none before it, so there its automatic builds wait for a click.
    private static let jumpToDest = """
        set target to slide number of dest
        		set current slide of d to dest
        		if n > 1 then
        			show previous
        			repeat 100 times
        				if (slide number of current slide of d) is not target then exit repeat
        				delay 0.01
        			end repeat
        			if (slide number of current slide of d) is not target then
        				set patience to 1
        				try
        					set patience to 1 + (transition duration of (get transition properties of item (n - 1) of shownSlides))
        				end try
        				show next
        				repeat (round (patience * 50)) times
        					if (slide number of current slide of d) is target then exit repeat
        					delay 0.02
        				end repeat
        				if (slide number of current slide of d) is not target then set current slide of d to dest
        			end if
        		end if
        """

    /// Picks slide `n` (clamped) among the slides that are not skipped and goes to it: in the
    /// running slideshow, in the editor, or by starting the slideshow from it.
    private static func go(_ n: Int, start: Bool) -> String {
        let action = """
            if playing then
            		\(jumpToDest)
            	else
            		\(start ? "start d from dest" : "set current slide of d to dest")
            	end if
            """
        return """
            \(tell)
            	if (count of documents) is 0 then return
            	set d to front document
            	set shownSlides to (slides of d whose skipped is false)
            	set n to \(n)
            	if n > (count of shownSlides) then set n to (count of shownSlides)
            	if n < 1 then return
            	set dest to item n of shownSlides
            	\(action)
            end tell
            """
    }

    static func source(for command: Command) -> String? {
        switch command {
        case .next:
            return "\(tell) to show next"
        case .previous:
            return "\(tell) to show previous"
        case .first:
            return go(1, start: false)
        case .last:
            return go(Int(Int32.max), start: false)
        case .goto(let n):
            return go(n, start: false)
        case .start(.beginning):
            return go(1, start: true)
        case .start(.slide(let n)):
            return go(n, start: true)
        case .start(.current):
            return """
                \(tell)
                	if (count of documents) is 0 then return
                	set d to front document
                	if not playing then start d from (current slide of d)
                end tell
                """
        case .stop:
            return """
                \(tell)
                	if playing and (count of documents) > 0 then stop front document
                end tell
                """
        case .refresh:
            return nil
        }
    }
}
