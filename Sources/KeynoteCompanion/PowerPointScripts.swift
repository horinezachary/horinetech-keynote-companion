import KeynoteCompanionCore

/// AppleScript for Microsoft PowerPoint for Mac.
///
/// PowerPoint numbers every slide, hidden ones included, so slide numbers and the count here do
/// too. The presenter notes are the text of the notes page's body placeholder (placeholder 2).
enum PowerPointScripts {
    private static let tell = "tell application id \"\(PresentationApp.powerpoint.bundleID)\""

    /// The slideshow's view, for the go-to commands.
    private static let showView = "(slide show view of slide show window 1)"
    /// The editor's view of the front presentation.
    private static let editView = "(view of document window 1)"

    static let read = """
        \(tell)
        	if (count of presentations) is 0 then return {false, "", 0, 0, ""}
        	set isPlaying to (count of slide show windows) > 0
        	set p to active presentation
        	set n to 0
        	if isPlaying then
        		try
        			set p to presentation of slide show window 1
        		end try
        		try
        			set n to slide index of (slide of \(showView))
        		end try
        	else
        		try
        			set n to slide index of (slide of \(editView))
        		on error
        			try
        				set n to slide index of (slide range of selection of document window 1)
        			end try
        		end try
        	end if
        	-- The black screen after the last slide has no slide.
        	if n is missing value then set n to 0
        	set docName to name of p
        	set slideTotal to count of slides of p
        	set nt to ""
        	if n > 0 and n ≤ slideTotal then
        		try
        			set nt to content of text range of text frame of place holder 2 of notes page of slide n of p
        		end try
        	end if
        	return {isPlaying, docName, n, slideTotal, nt}
        end tell
        """

    /// Waits up to two seconds for a slideshow window to appear after `run slide show`.
    private static let waitForShow = """
        repeat 40 times
        		if (count of slide show windows) > 0 then exit repeat
        		delay 0.05
        	end repeat
        """

    /// Brings the playing slideshow to slide `n` (already clamped to 1...total).
    ///
    /// PowerPoint cannot jump within a slideshow: its `go to slide` takes only the editor's view
    /// and answers "Parameter error" for a slideshow, and a show started from a slide range cannot
    /// leave that range. So this steps there with next and previous, from the current slide or
    /// from the first or last one, whichever is nearest. The slides on the way flash past and
    /// their animations are stepped through.
    ///
    /// Not every slide can be reached: hidden slides are passed over, and a deck can be set to
    /// show only a range. So the loop also stops when it runs onto the end screen, when the slide
    /// stops changing (more steps than a slide would have animations), or when the show wraps.
    private static let stepToN = """
        set v to \(showView)
        	set c to slide index of (slide of v)
        	if c is missing value then set c to total + 1
        	set d to c - n
        	if d < 0 then set d to -d
        	set goingForward to missing value
        	if n ≤ 1 or (n - 1) < d then
        		go to first slide v
        		set goingForward to true
        	else if n ≥ total or (total - n) < d then
        		go to last slide v
        		set goingForward to false
        	end if
        	set c to slide index of (slide of v)
        	if c is missing value then set c to total + 1
        	if goingForward is missing value then set goingForward to c < n
        	-- Going back lands on a slide with its animations already played. So pass it by one
        	-- slide and come forward onto it, as if it had been reached with next.
        	set t to n
        	if (not goingForward) and c > n then set t to n - 1
        	set stuck to 0
        	repeat 2000 times
        		if goingForward and c ≥ t then exit repeat
        		if (not goingForward) and c ≤ t then exit repeat
        		set p to c
        		if goingForward then
        			go to next slide v
        		else
        			go to previous slide v
        		end if
        		set c to slide index of (slide of v)
        		if c is missing value then
        			-- The end screen: nothing from here on can be shown. Back onto the last slide.
        			go to previous slide v
        			exit repeat
        		end if
        		if c = p then
        			set stuck to stuck + 1
        			if stuck > 60 then exit repeat
        		else
        			set stuck to 0
        			if goingForward and c < p then exit repeat
        		end if
        	end repeat
        	if t < n and c ≤ t then go to next slide v
        """

    /// Goes to slide `n` (clamped to the deck) in the playing slideshow, or in the editor when no
    /// slideshow is playing.
    private static func go(_ n: Int) -> String {
        """
        \(tell)
        	if (count of presentations) is 0 then return
        	set n to \(n)
        	set inShow to (count of slide show windows) > 0
        	if inShow then
        		set total to count of slides of (presentation of slide show window 1)
        	else
        		set total to count of slides of active presentation
        	end if
        	if n > total then set n to total
        	if n < 1 then return
        	if inShow then
        		\(stepToN)
        	else
        		go to slide \(editView) number n
        	end if
        end tell
        """
    }

    /// Moves one slide forward or back. In the editor this moves the selection.
    private static func step(_ delta: Int) -> String {
        let showCommand = delta > 0 ? "go to next slide" : "go to previous slide"
        return """
            \(tell)
            	if (count of presentations) is 0 then return
            	if (count of slide show windows) > 0 then
            		\(showCommand) \(showView)
            	else
            		set n to (slide index of (slide of \(editView))) + (\(delta))
            		if n ≥ 1 and n ≤ (count of slides of active presentation) then
            			go to slide \(editView) number n
            		end if
            	end if
            end tell
            """
    }

    /// Starts the slideshow, then brings it to the slide `target` evaluates to (an AppleScript
    /// expression evaluated before the show starts). A show always opens on its first slide, so
    /// slides on the way to the target flash past. With `onlyIfStopped`, a show that is already
    /// playing is left where it is.
    private static func start(at target: String, onlyIfStopped: Bool = false) -> String {
        """
        \(tell)
        	if (count of presentations) is 0 then return
        	set n to 1
        	try
        		set n to \(target)
        	end try
        	if (count of slide show windows) is 0 then
        		run slide show (slide show settings of active presentation)
        		\(waitForShow)
        	else if \(onlyIfStopped) then
        		return
        	end if
        	if (count of slide show windows) is 0 then return
        	set total to count of slides of (presentation of slide show window 1)
        	if n > total then set n to total
        	if n < 1 then set n to 1
        	\(stepToN)
        end tell
        """
    }

    static func source(for command: Command) -> String? {
        switch command {
        case .next:
            return step(1)
        case .previous:
            return step(-1)
        case .first:
            return go(1)
        case .last:
            return go(Int(Int32.max))
        case .goto(let n):
            return go(n)
        case .start(.beginning):
            return start(at: "1")
        case .start(.slide(let n)):
            return start(at: String(n))
        case .start(.current):
            return start(at: "slide index of (slide of \(editView))", onlyIfStopped: true)
        case .stop:
            return """
                \(tell)
                	if (count of slide show windows) > 0 then exit slide show \(showView)
                end tell
                """
        case .refresh:
            return nil
        }
    }
}
