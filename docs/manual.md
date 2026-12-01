# AUdit manual

## Start here

Choose **File → Open…** and pick an audio file. You’ll see its waveform, with time along the top and a lane for each channel. Taller peaks show higher levels. Click a spot in the waveform, then click the play button below it to listen from there.

![A stereo file open in AUdit. Blue outlines mark the selected passage, the transport and the selection controls.](images/editor-overview.png)

Drag across a passage to select it. The **Start** and **Finish** brackets mark the edges of your edit. Drag either bracket to move it, or check the times and length below the controls. Click **Play Selection** to hear what you marked. When you zoom in, look at the small overview below the waveform to see where you are in the file.

Use **Selection Ends…** to see both edges up close. Before you cut, open **Compare Edit…** to switch between the original and the proposed cut and hear the join.

To work with more than one recording, choose **File → New → New Project** or add tracks to the sound you have open. A single ruler lines up the clips on every track. Drag a clip by its name to move it. Open **Clip Settings…** to enter its position, trim or fades. Use the track headers to mute or solo tracks, arm them for recording and open their settings. Save as a project to keep the clips and tracks open for editing. Export a mix to share the sound as one file. [Edit clips and mix a project](#edit-clips-and-mix-a-project) · [Save and export](#save-and-export)

![Two tracks in a project. The clip blocks show where the keys and bass play together and where each track has gaps.](images/timeline.png)

Open this guide from **Help → AUdit Help** or press **F1**. Search for the task or use **Contents**. In Help Viewer, click **View full size** to read small labels in a screenshot. Click **Back** to return to the steps.

The key examples use the **Default** preset. Check your keys under **AUdit → Keyboard Shortcuts…**. With VoiceOver, browse this guide by heading or link. Interact with a shortcut table to read it by row or column.

### Choose a task

- [Open a sound or a project](#open-a-sound-or-a-project) · [Navigate the waveform](#navigate-the-waveform) · [Mark a selection](#mark-recall-and-measure-a-selection)
- [Trim a passage by ear](#trim-a-passage-by-ear) · [Edit clips and mix a project](#edit-clips-and-mix-a-project) · [Apply and compare effects](#apply-and-compare-effects)
- [Record a mic or Mac audio](#record-hardware-or-mac-audio) · [Start a Quick Recording](#start-a-quick-recording) · [Set up a multitrack recording](#set-up-a-multitrack-recording)
- [Chain effects and plug-ins](#chain-built-in-effects-and-plug-ins) · [Find speech, sounds and level changes](#find-hear-and-edit-passages-with-audio-analysis) · [Correct or export captions](#correct-translate-and-export-timed-captions)
- [Measure speed, wow and flutter](#set-playback-speed-and-measure-wow-and-flutter) · [Save your work](#save-and-export) · [Export one or more formats](#export-one-or-more-formats) · [Process a folder of recordings](#process-a-folder-of-recordings)
- [Use VoiceOver and customise shortcuts](#use-voiceover-and-customise-shortcuts) · [Look up a setting](#settings-reference) · [Find a default shortcut](#default-keyboard-shortcuts) · [Check for updates](#check-for-updates)

### What the editor measures

The **playhead** marks where you are. The **brackets** mark the span you want to edit. The **view** is what you can see at this zoom. Add a **marker** when you want to get back to a point after you move the brackets.

A sample frame has one sample per channel at the same point in time. A stereo frame contains a left sample and a right sample. At 48,000 Hz, the range from frame 48,000 to 96,000 starts one second into the file and lasts one second. The finish is the first frame past the selection. To insert sound at a single point, set both brackets to the same frame.

In a project, check **Edit target** before you make a change. It shows which tracks, channels and time range the edit will use. **Tools → Read Aloud → Read Edit Target** reads all three. Each clip plays a slice of a source file, and clips can overlap. Arm a track to record to it. Use **Monitor** to hear a hardware input or **Solo** to hear one track on its own.

On a **dBFS** meter, 0 is the top of the scale. A peak near 0 leaves little room for a louder sound. **RMS** measures average signal energy over a span, and **LUFS** measures loudness. Gain changes the level by the amount shown in **dB**. At 0 dB the level stays the same. Use playback volume for your speakers or headphones. Adjust track or master gain to change the mix you export.

### Find a feature by menu

- **AUdit** has **About AUdit**, **Settings…** and **Keyboard Shortcuts…**. About shows the version and links to the developer’s site. Direct downloads with updates enabled also have [update commands](#check-for-updates). **Services** shows the macOS services for your selection. **Hide AUdit**, **Hide Others** and **Show All** change which apps you can see. **Quit AUdit** finishes project recording and dictation and asks about unsaved work.
- Use **File** to open, save, import or export. Use **Edit** to change a sound, a selection or a track. Find markers, zoom, channel controls, toolbar setup and peak hold in **View**.
- **Effects** has sound processors and insert chains. **Controls** has playback, recording, seeking and output options. **Analysis** finds sounds, measures levels and opens the caption and spatial audio tools. Look in **Tools** for generators, batch jobs, file and speech tools, **Expression Evaluator**, **Speed and Wow & Flutter…** and **Read Aloud**.
- Use **Window** to arrange documents or switch windows. **Help** opens the guide and includes **Donate to AUdit**. [Support AUdit](#support-audit)

If a menu item is dim, check the front window and your selection. For example, **Tools → Generate → Tone…** needs a waveform. **Apply Plug-ins to Selection…** needs a span with audio that the plug-in can handle. **Record Armed Tracks** needs an unlocked, armed track with an input.

Cut, Copy, Paste, Select All, Undo and Redo work on text while a text field has focus. Click the waveform or a track lane to get back to editing sound. Open **Edit → Undo History…** to see the edits in the document. [Browse and restore edit history](#browse-and-restore-edit-history)

### Check for updates

Choose **AUdit → Check for Updates…** to look for a new version. If AUdit finds one, it asks before installing it. AUdit may need to restart. You’ll get the usual chance to save any unsaved work before it quits.

Turn on **AUdit → Automatically Check for Updates** to let AUdit check in the background. This starts off. Neither command has a default key. Search for “updates” in **AUdit → Keyboard Shortcuts…** to assign one.

![Searching for updates in Keyboard Shortcuts shows Automatically Check for Updates and Check for Updates.](images/update-commands.png)

These commands appear in direct downloads and source builds that have updates enabled. For a Mac App Store copy, check for updates in the App Store.

## Open a sound or a project

Choose **File → Open…** and pick a sound file. AUdit opens it in the waveform and selects the whole sound. To start with an empty waveform, choose **File → New → New Sound**. To arrange clips on a timeline, choose **File → New → New Project** or add a track to the sound you have open.

![The open audit-demo.wav file in a waveform window. Both channels share the ruler at the top.](images/waveform.png)

To close several files, first finish any recording or processing. Choose **File → Close All Documents**. AUdit asks what to do with each unsaved document. If you cancel, the current file and the rest stay open.

### Make room for your work

To group windows in tabs, choose **Window → Merge All Windows**. Use **Move Tab to New Window** to pull one tab out. Choose **Float Editor Window** to keep an editor above the other windows. **Controls → Control Window** opens a small set of controls for the active sound. Use **Settings → Display** to put the waveform transport below or beside the editor, or to hide it.

In the **Window** menu, **Cascade Document Windows** stacks windows so you can reach each title bar. **Tile Document Windows Horizontally** stacks the editors top to bottom. **Tile Document Windows Vertically** puts them side by side. AUdit tiles the visible editors on each screen in the current Space, keeping tabs together and floating windows above the other editors. If the smallest window sizes still won’t fit in rows or columns, AUdit cascades them.

In **Settings → Display**, turn on **Automatically tile document windows when a document opens or closes** to tile those windows from top to bottom. The setting starts off. With it on, one remaining editor fills the space. Full-screen and minimised windows stay put.

## Trim a passage by ear

### Try a cut on an example sound

1. Open a copy of a sound you can practise on. Drag across a short passage with audio on either side. The screenshot shows a cut from 6.8 to 14.1 seconds. Drag **Start** or **Finish** to move that edge, or enter the times in **Edit → Selection → Set Selection…** with **Seconds** selected.
2. Click **Preview Cut** below the waveform. You can also choose **Controls → Playback Ranges → Preview Cut** or press **Option+P**. Listen for the join. If it sounds abrupt, move a bracket and try the preview again.

   ![The waveform selection runs from 6.8 to 14.1 seconds. The Preview Cut button is below the waveform.](images/trim-cut.png)

3. Choose **Edit → Delete Selection** or press **Backspace**. Play across the join to check it. Use **Edit → Undo** or **Command+Z** to put the passage back. To keep both versions, repeat the edit and choose **File → Save As…**.

Use **Compare Edit…** to switch between the two versions or hear whether a short crossfade smooths the join. [Mark, recall and measure a selection](#mark-recall-and-measure-a-selection)

### Find both boundaries while listening

Use **Play** and **Pause** or press **Space** to start and pause at the point you hear. The **Left** and **Right** keys jump by one tenth of the view by default. For example, with ten seconds on screen, one press moves one second. Press **Up** to zoom in for a smaller jump or **Down** to zoom out.

If you go past the start, pause and hold **J** or **F5** to hear the audio wind back. Let go at the right spot, then press **[** or **I** to mark **Start**. Play to the end of the passage and press **]** or **O**. To wind forward while paused, hold **L** or **F6**. For half speed, hold **K** and press **J** or **L**. Let go of either key to pause.

Under **Settings → Transport → Rewind and fast-forward when paused**, choose how to wind. **Hold to wind** is the default. A menu or accessibility button in this mode plays one zoom step, then pauses. **Jump one step silently** uses your seek distance and stays paused. **Keep winding** starts on one press. Use Space to stop winding. During normal playback, J and L start continuous winding. Set a speed for each direction in **Transport**.

Play, Stop, rewind, fast-forward and the bracket commands use the frame you hear at that point. You can set either bracket during playback. Changing the speed or edit channels during a waveform audition keeps its finish and loop pass. Normal playback uses the **Playing** speech settings. Winding has its own settings.

Use **Option+[** or **Option+]** to hear up to a second on either side of the playhead. The brackets stay put. **Control+[** plays the whole selection. **Backspace**, **Forward Delete** or **Command+X** cuts it out. Cut also puts the audio on the clipboard. A cut during playback pauses at the join. A cut made while paused or stopped keeps that state. **Command+Z** brings back the audio and the brackets. To keep the rest of the sound in place, turn off **Close gap after Cut or Delete**. The edit leaves silence in the marked span.

## Browse and restore edit history

Choose **Edit → Undo History…** in an open sound or project. The **Edits** list shows each edit and its time, newest first. **Starting State** is the sound before the first edit. **Current** marks what’s in the editor, and **Saved** marks the last saved version if it’s still in the list. Choose an **Undo** row to go back or a **Redo** row to go forward.

![Undo History with a version selected and the playback and Restore Version controls under the waveform.](images/history.png)

1. Type part of a name into **Search Edits** to narrow the list. Click a row or use the arrow keys when the list has focus. With VoiceOver, interact with the list to read the rows and their status. **Show Current** clears the search and picks the version in the editor.
2. Compare **Selected Version** and **Current Version**. Both show the same time scale, the brackets, the preview range and a moving playhead. A stereo waveform shows two lanes, and a waveform with three or more channels shows them in one lane. A project can show up to eight lanes, with track names when there’s room. Larger projects share the lanes. A filled clip plays in the mix, an outline marks an inactive clip and a dashed line means the source file is missing.

   With VoiceOver, move from the version’s duration to its overview to read the channel or track count, playhead and any partial selection. When each track has its own lane, you can also read its name and whether it’s active.
3. Click **Play Selected** and **Play Current** to hear the two versions. AUdit plays up to eight seconds in a partial selection or from the playhead. At the end of a file it starts a little earlier. Change **Preview Start** and check the times beside it to hear another spot. Switch versions while playing to keep your place if it fits the other version. Each project preview uses that version’s tracks, mix and inserts. Preview pauses the editor. Click **Stop Preview** or go to another window to stop.
4. Check the number of undo or redo steps beside **Restore Version**. Click it to move to the chosen version. You can redo later steps until you make a new edit. **Edit → Undo** and **Edit → Redo** move one step at a time in the editor or in Undo History when focus is outside the search field. Finish any recording or processing first. If an open project is missing media, locate it before you preview or restore.

The list starts over when you reopen a document. When you have the version you want, return to the editor and use **File → Save**. Use **Save As…** or **Save Project As…** to keep a separate copy. Saving to an audio file writes the mix. Save as a project to keep the tracks and mark that version **Saved**.

Search for **Undo History** in **Keyboard Shortcuts…** to bind its menu item and controls. **Search Edits — Focus** takes you to the search box. **Edits — Focus** returns to the list. You can assign keys to focus or change the **Preview Start** slider.

## Navigate the waveform

Click to move the playhead or drag across a passage to select it. To move one edge, drag its bracket and watch the start, finish and length as you go. As you scroll, the ruler keeps its ticks at the same times or sample frames.

![Named markers on the ruler and a small view of the whole file below the waveform.](images/waveform-navigation.png)

### Pan, zoom and find your place

Scroll sideways with two fingers to pan the waveform or spectrogram. Pinch to zoom around the pointer. The playhead and brackets stay in place. **Previous Zoom** takes you back to the view before the gesture, even if the view kept moving after you let go.

With a mouse, use the zoom buttons or the overview below the waveform. The box in the overview shows the part you can see at the current zoom. Drag the box to scroll the waveform or pull a grip to widen or narrow the view. The playhead and brackets stay put, and the view holds until you seek or play. Click in the overview to move the playhead. **View → Zoom** has **Scroll View Backward**, **Scroll View Forward**, **Zoom In**, **Zoom Out** and **Previous Zoom**. With VoiceOver, find the same actions on the overview.

To extend a selection beyond the view, hold the drag at the edge. Press **Escape** before you let go to put the old selection and view back. Click the selection readout beside the playhead time to type exact bounds. The finish is the first frame outside the selection.

### Use the pointer or keys

Secondary-click for commands at the pointer and actions for the current range. Secondary-drag to mark a preview range and keep the edit brackets. For a primary drag, turn on **Draw Preview Range** in the Selection controls or **View → Selection**. The dashed line shows the new range. Let go to set it or press Escape to keep the old one. A click still seeks. Turn the tool off to go back to selecting with a drag. In the spectrogram, a primary drag still marks time and frequency. The classic mouse option uses primary and secondary clicks for the two brackets.

**Edit → Selection** has commands to set, mark or nudge the brackets and trim the file. In **View**, use **Selection** for saved ranges and channels, **Markers** for marks and **Zoom** for the view. Press **M** or **Control+Q** to drop a marker at the playhead.

Use **Shift+[** to move the start earlier or **Shift+Option+[** to move it later. Use those modifiers with **]** for the finish. **Shift+Left/Right** also moves the start. Add **Control** to move the finish. The fine step starts at 0.01 seconds. While paused, a nudge plays a short clip near the moved bracket and keeps the playhead where it is. Set the step in **Settings → Editing → Selection edges**. The four coarse nudge commands have no default keys. Set the arrow seek and skip distances in **Settings → Transport**.

For a fixed jump, use **Controls → Navigate → Seek Backward by Time** or **Seek Forward by Time**. Choose 0.1 second, 1 second, 10 seconds, 1 minute, 10 minutes or 1 hour. The jump leaves the brackets in place at any zoom. A seek inside a playing range keeps its finish and the current pass in a waveform loop. A seek outside it pauses at the new point. Each direction and interval has its own unassigned action in **Keyboard Shortcuts…**.

## File and window commands

### Bring in a sound

- **File → New → New Sound** uses the sample rate and channel count in Settings. **New Project** opens the selected template or an empty timeline. **Mono Track** and **Stereo Track** add a lane to the open document. If you add a track to a waveform, AUdit puts the original sound on the first track.
- **File → Open…** opens sound files and projects. To open a sound from the web, use **Open URL…**. Paste an HTTPS link into **Audio file URL** and click **Open Sound**. Use **Save As…** to keep a copy on your Mac. **Open Recent…** lists your recent files. Select one and click **Open**. **Clear Recent Documents** clears that list.

  ![Open URL dialog with the Audio file URL field and Open Sound button.](images/open-url.png)

- **File → Import → Import and Create…** puts one file into an empty waveform. In a waveform that has audio, or when you choose more than one file, it adds tracks. **Import and Replace…** replaces a sound or the clips on one selected, unlocked track. On a track the new clip starts at frame zero. AUdit marks it as the selection. Use Undo to bring back the old clips. Use **Open…** if each recording needs its own window.

### Save and inspect files

- **Save** writes the active document. **Save As…** asks for a new path. Use **Save Project As…** to keep the edit on separate tracks. **Save All** saves open documents with changes and asks where to put each new file. Locate missing media before you save the affected project. A cancelled or failed save stops the queue. **Close Window** closes the active window. **Close All Documents** asks about each unsaved document.
- **File Information…** shows the file path, duration, sample rate and counts for frames, channels and markers. It shows the container, codec and sample format if the file has them. Edit title, artist, album artist, album, composer, genre, date, disc and track numbers, copyright and comments. Put one value per line in a tag field. **Comment** takes one value that can span lines. **Choose Artwork…** takes a PNG or JPEG front cover up to 16 MiB. **Remove Artwork** clears it. Click **Apply Information**, then **Save**. Undo brings back the old tags and art. For a project, the window counts tracks, clips and media files.

  ![File Information with the Title, Artist and Album fields called out.](images/file-information.png)

- **Export Audio…** opens the export window. **Save Selection As…** writes a waveform selection. **Export Selected Tracks…** opens export with a file per selected track. To send a stereo mix and keep the tracks, save the project first, then export **Entire project**.

### Switch windows

Use **Window → Next Sound Document** to cycle through waveforms or **Switch Between Waveform and Control** to switch to or from the floating transport. **Minimise** sends a window to the Dock. **Zoom** uses macOS window sizing. Pick an open window at the bottom of the menu. [Tabs and tiled windows](#open-a-sound-or-a-project)

## Mark, recall and measure a selection

Drag across the waveform to mark a passage. You can click to move the playhead and keep the brackets where they are.

To enter exact times, click the selection readout or choose **Edit → Selection → Set Selection…**. Under **Units**, choose **Sample frames** or **Seconds**. Enter **Selection start** and **Selection finish**, then click **Apply**. AUdit rounds seconds to the nearest frame. The finish can match the start or follow it. You can set either to the end of the file. To move the playhead by typing a position, choose **Controls → Navigate → Go to Position…**, use either unit and click **Go**.

![Set Selection fields showing frame 163200 for Selection start and frame 338400 for Selection finish.](images/selection.png)

### Check the start and finish

1. Mark a range with audio and click **Selection Ends…**, or find it under **Edit → Selection**. Each side has a close-up of the wave and shows its time and frame.
2. Set **Context on Each Side** to 10 ms, 50 ms, 250 ms, 1 second or 3 seconds. The default is 250 ms. Use **Earlier** or **Later** in the side you want to move. These use **Fine nudge**. If that step is a percentage, it uses the span of that panel. You can see the bracket move as you work. While paused, you can hear a short clip near the new point.

   ![Selection Ends with separate waveforms, times and play buttons for the start and finish.](images/selection-ends.png)

3. Click **Audition Start** or **Audition Finish** to hear that edge on the selected channels or in the project mix. Click **Preview Cut** to hear the cut with the current gap setting. Use **Stop Playback** to stop, then **Close** to go back with your new brackets.

With VoiceOver, read the frame and peak level for each side. You can bind the nudge and play buttons in **Keyboard Shortcuts…**.

### Compare two versions of a passage

1. Click **Compare Edit…** below the waveform or choose it in **Edit → Selection**. The panel sits beside a wide editor and opens as a sheet in a small window. The two close-ups show the original audio. Check the edit target at the top.
2. Use **Close Gap** to choose how the cut works. It starts with your edit preference. Turn it off to keep the timing and leave silence. With it on, **Use Short Crossfade** works when there is room on both sides of a cut across all waveform channels. It also works at a join that can crossfade on one project track.
3. Click **Play Original** and **Play Proposed** to hear how the join changes. Both play all waveform channels or the full project mix. Switch while you listen to compare the same part of the sound. The panel shows the old and new lengths and how far later audio will move. Check peak, RMS, join and loudness readings where the panel has them.
4. Click **Stop** to end playback. Click **Apply Edit** to make the change. If you change your mind, **Undo** reverses it in one step. Click **Close** to leave the sound as it was. Search for **Compare Edit** in **Keyboard Shortcuts…** to assign keys to its controls.

### Change a marked range

- **Select All** marks the full sound. **Set Selection Start** and **Set Selection Finish** use the playhead. **Nudge Start Earlier/Later** and **Nudge Finish Earlier/Later** use the fine step. For larger moves use **Nudge Start Earlier by Coarse Step**, **Nudge Start Later by Coarse Step**, **Nudge Finish Earlier by Coarse Step** or **Nudge Finish Later by Coarse Step**. A bracket stops at the edge of the file or the other bracket.
- For a waveform, **Edit → Selection** and the waveform’s context menu have **Snap Start to Zero Crossing**, **Snap Finish to Zero Crossing** and **Snap Both Brackets to Zero Crossings**. The commands use the reference channel and search radius in **Settings → Editing**. AUdit reports the new position or tells you if it found no crossing. Listen to **Preview Cut** to check the join.
- **Move Start to Beginning** or **Move Finish to End** extends the range to that edge of the file. **Move Start to Finish** or **Move Finish to Start** puts both brackets at the chosen point.
- **View → Selection → Select Visible Range** marks the part on screen. **Previous Selection** puts back the last pair of brackets. **Store Selection Range** remembers one range in the open waveform. Use **Recall Selection Range** to get it back after working elsewhere. To keep a point with a supported audio file, use a named marker.
- **Select Channels…** lets you choose which channels to edit or hear. Choices take effect as you make them. At least one stays on. **Select All** restores the full set. Click **Done** to close it. In a supported file you can also use **Select All Channels**, **Left Only**, **Right Only**, **Toggle Left Channel** or **Toggle Right Channel**.
- To keep just a phrase, mark it, check it with **Play Selection**, and choose **Trim to Selection**. **Trim Beginning** cuts what comes before **Start**. **Trim End** cuts what follows **Finish**. **Copy Selection to File…** writes the phrase to a new file and keeps the open sound intact. To trim quiet ends, use the threshold and preview in **Trim Silence…**.
- Under **Edit → Replace**, **Selection with Silence** clears the marked audio and keeps its length. **Selection with Tone…** or **Selection with Noise…** opens a generator set to that length. Use these when other tracks must keep their timing.

### Save and recall named ranges

Mark a passage in a waveform or project. Choose **Edit → Selection → Save Named Range…**, enter a **Range name** and click **Save**. Ranges can overlap. To find one again, open **View → Named Ranges…** and use **Search Named Ranges** with a name, time or frame. Select a row to see its bounds and length.

![Named Ranges with two saved passages and buttons to recall, play or export them.](images/named-ranges.png)

- **Recall Range** moves the brackets and keeps the playhead and edit target. **Audition Range** plays the selected channels or project mix. **Loop Range** repeats until you click **Stop Audition**.
- Use **Rename Range…** to change the name or **Set Range Bounds…** to change the **Range start** and **Range finish** in frames or seconds. Click **Apply** to keep the new bounds. **Delete Range** removes the row. You can undo these changes.
- Click **Export Range…** for one or **Export Named Ranges…** for a set. For a set, clear any boxes you want to leave out. Pick the formats and folder. AUdit uses the range name for each file. Click **Close** to go back to the list.

Save the document to keep its ranges. An audio file stores them in a macOS extended attribute. Use a disk that supports these attributes and keep them when you move the file. Projects store the list inside the project file.

When you insert time, later ranges move and a range that spans the new audio grows. When you cut time, affected ranges shrink or go away and later ranges move back. If you change the length on just some tracks or some waveform channels, the shared range times stay in place. Undo puts back the ranges with the audio.

## Markers and zoom

To mark a point you want to find again, click the waveform and choose **View → Markers → Add Marker at Playhead**. Use **Add Marker at Selection Start** or **Add Marker at Selection Finish** to mark a bracket. While you listen, press **M** or **Control+Q** to drop a marker without pausing. To hear VoiceOver announce new markers, go to **Settings → Accessibility**, choose **Playing** and turn on **Markers added**.

To give a mark a name, choose **Add or Move Marker…**. Set **Units**, **Position** and **Marker name**. Click **Apply**. At an existing marker, the same sheet lets you rename it or move it to a free frame. Undo reverses the change.

![Waveform Markers shows the selected Break marker and the buttons below it.](images/marker-list.png)

### Find a marker or select between two

Click a flag or name below the ruler to seek to the marker. Double-click to edit it. The small view of the full file shows a tick for each mark.

If the names crowd together, choose **View → Markers → Markers…**. Type a name, time or frame in **Search Markers**. Click a row or press Return to move to the list. Use **Go to Marker**, **Rename or Move Marker…**, **Delete Marker**, **Set Selection Start** or **Set Selection Finish**. Undo restores a deleted mark. With VoiceOver, the rows read out the name, time and frame. Click **Close** or press **Escape** to go back to the waveform.

- **Go to Previous Marker** and **Go to Next Marker** move the playhead and keep the brackets. **Rename Last Marker…** names the last mark you dropped. **Audition Around Marker** plays on both sides of the nearest marker or the row selected in the list. **Bracket preview (seconds)** sets the time on each side. At a file edge, you hear as much audio as fits.
- Choose **Edit → Selection → Select Between Markers…**. Pick a **Start marker** and a later **Finish marker**. Each choice shows the name, time and frame. Check **Duration**, then click **Apply**. The playhead, view and channels stay put. Use **Play Selection** to check it by ear or **Zoom to Selection** for a closer look.
- **Select Previous Marker Interval** and **Select Next Marker Interval** move both brackets to the next span in that direction. The start and end of the sound count as edges. Use **Move Start to Previous Marker**, **Move Start to Next Marker**, **Move Finish to Previous Marker** or **Move Finish to Next Marker** to move just one edge. If the start goes past the finish, the finish moves to the end of the file. If the finish moves before the start, the start moves to the beginning.
- Use **Auto Mark…** to find where sound comes back after silence in the selection. Set **Audio threshold (dBFS)** and **Minimum silence between markers (seconds)**, then click **Add Markers**. A lower threshold finds softer sound. A longer gap lets you skip short pauses within a song or sentence. Listen at the marks before you split or export by marker.

### Change what you see

- Use **View → Zoom → Zoom In** or **Zoom Out**. In the editor, **Up** and **Down** do the same thing. **Show Entire File** fits the sound in the window. **Zoom to Selection** or **Zoom to Preview Range** fits the chosen span. **Previous Zoom** goes back one view.
- **Zoom 1:1** shows about one frame per point. **Zoom 10:1** shows about ten points per frame. Choose **Show One Second**, **Show Ten Seconds**, **Show One Minute** or **Show One Hour** for a set span. To use your own span, choose **Specify Zoom…** and enter a positive number in **Visible seconds**. **Recall Custom Zoom** uses your last number.
- **Increase Amplitude Scale**, **Decrease Amplitude Scale** and **Reset Amplitude Scale** change the height of the wave. Use them to see quiet samples. The gain stays the same.
- **Scroll View Backward** and **Scroll View Forward** move the view by half its width. **Controls → Navigate → Seek One Page Backward** or **Seek One Page Forward** moves the playhead by the whole view.

### Work at the pointer

In the waveform’s context menu, **Play from Here**, **Set Start Here** and **Set Finish Here** use the pointer. Cut, Copy, Paste, Delete Selection, Play Selection, Preview Cut, Peak Normalise, Change Volume and Noise Reduction use the current edit target. The menu also has the fine nudge and zero-crossing commands. On a project track, it has the four fine nudges. The analysis commands open the pane or work on the selection. Secondary-drag to get playback and zoom commands for that span. With the classic mouse option on, use Control-click to open the menu.

### Inspect frequencies in a waveform

Choose **View → Show Spectrogram** to see frequencies in hertz below the waveform. Time runs from left to right, and a brighter patch means a higher level. Both panes share the playhead, brackets and time range. The spectrogram starts hidden and follows the first selected channel when you show it.

To view another channel, choose **View → Spectrogram Channel…**. Pick a channel or **Follow Edit Channels**, then click **Set Channel**. Click **Cancel** to keep the current view. Drag the divider to give either pane more room. You can also use **Increase Spectrogram Height**, **Decrease Spectrogram Height** or **Reset Spectrogram Height** in **View → Spectrogram Height**.

![A stereo waveform above a spectrogram of the same music. The lower pane shows how its frequencies change.](images/spectrogram.png)

Click a point to see its time and frequency. Double-click it or choose **View → Inspect Spectrogram…** to type a **Sample frame** and **Frequency (Hz)**. Read the channel, time, nearest measured frequency and level in dBFS. **Show Point** marks it and scrolls to it if needed. Click **Close** to leave the sheet. Zoom in to look at a click or other brief sound. Zoomed out, the plot shows a set of sample windows.

Drag across to set the time brackets and clear any frequency range. Drag across and up or down to mark a box in time and frequency. For exact bounds, open **Edit → Selection → Set Spectral Selection…**. Enter **Start frame**, **Finish frame**, **Low frequency (Hz)** and **High frequency (Hz)**, then click **Set Selection**. These time bounds also set the waveform brackets. You can still move the edit brackets on their own. **Clear Spectral Selection** clears the frequency range and keeps the brackets.

To reduce a hum, select its band and time span in the affected channel. Choose **Effects → Attenuate Spectral Selection…**. The span must cover at least three frames. Set **Attenuation (dB)** from 0.1 to 60 dB. It starts at 18 dB. Play **Original**, **Processed** and **Removed Signal** to hear what will change. The preview pauses the document and plays just that channel. It uses your effect preview settings and lasts up to 30 seconds. Click **Stop** to stop the preview, **Cancel** to close the sheet or **Apply** to process the span. AUdit fades in and out at the edges of the selected span. It leaves the other channels and frames intact. Use **Edit → Undo** to restore the sound.

## Transport and playback ranges

Click **Play** to listen from the playhead. **Play or Pause** toggles playback. **Pause** leaves the playhead at the point you hear. Use **Stop** to stop the transport or **Controls → Stop and Return** to go back to where playback began. Use **Rewind** and **Fast Forward** to hear the sound as you move. To hear a mistake again, pause, wind back and play. The brackets stay put.

![The transport row with Rewind, Play, Stop, Fast Forward and Record above the selection controls.](images/transport-controls.png)

**Decrease Playback Speed** and **Increase Playback Speed** divide or multiply waveform play speed by 1.25. The range is 0.125× to 16×. **Normal Playback Speed** brings it back to 1×. Use an effect to change the speed of the file you deliver.

For half speed in a waveform or project, use **Controls → Slow Playback Forward** or **Slow Playback Backward**. Playback goes on until you pause, stop or reach the edge. To play for as long as you hold a key, hold **K** and press **L** to go forward or **J** to go back. Release either key to pause. With **K** still down, press either direction to go on. Press and release **K** on its own for **Play**.

### Move the playhead and audition a passage

Under **Controls → Navigate**, choose **Go to Beginning** or **Go to End** to move to a file edge. Choose **Go to Selection Start** or **Go to Selection Finish** to move to a bracket. **Seek Backward** and **Seek Forward** use your seek step. **Skip Backward** and **Skip Forward** use your skip step. **Seek Backward by Time** and **Seek Forward by Time** jump from a tenth of a second to an hour. **Find Audio…** goes to the next sound on a selected channel that meets **Audio threshold (dBFS)**. The threshold starts at −40 dBFS. Try a lower value if it skips soft speech.

Under **Controls → Playback Ranges**, **Play Selection** plays from the start bracket to the finish. **Preview Before Start** and **Preview Before Finish** use **Bracket preview (seconds)** to play the lead-in to each edge. **Play from Selection Finish** plays from that bracket. **Play from Pointer** starts under the pointer. **Preview Cut** plays the cut with your current gap setting.

**Play One Second Before Playhead** (**Option+[**) and **Play One Second After Playhead** (**Option+]**) play forward on the chosen side. They play a shorter span near an edge. At the file start you can play after it. At the end you can play before it. **Audition Around Playhead** plays up to one second on each side in one pass. All of these keep the playhead and brackets in place. Use **Stop** to end a preview. Assign keys for **Audition Around Playhead** or **Stop and Return** in **Keyboard Shortcuts…**.

### Keep a separate preview range

In a waveform, click **Draw Preview Range** and drag to mark the part you want to hear. Your edit brackets stay in place. Or open **Set Preview Range…** and type **Preview start** and **Preview finish**, in frames or seconds. The finish is the first frame outside the range. You can also move the playhead and use **Set Preview Start** or **Set Preview Finish**. If one edge moves past the other, the range shrinks to that point.

Once the range has audio, use **Play Preview Range** or **View → Zoom → Zoom to Preview Range**. **Clear Preview Range** removes it. Editing the waveform clears it too. You can hide the dashed line in **Settings → Editing** or bind any of these commands in **Keyboard Shortcuts…**.

![The dashed Preview Range overlaps a blue editing selection. Both ranges stay on screen.](images/preview-range.png)

### Measure a cut

Choose **Controls → Playback Ranges → Measure Preview Cut…**. For a whole project use **Edit → All Tracks → Measure Preview Cut in All Tracks…**. The report uses your cut preview times and compares lengths, sample peaks and RMS levels. In a project it measures the mix. **Possible abrupt join** means the sample step at the cut reached the limit in **Settings → Transport**. If you turn on integrated loudness and the sound can be measured, the report shows it too. Close it to return to the edit.

### Set up three playback buttons

Set **Play 1**, **Play 2** and **Play 3** in **Settings → Transport**. They start with **Entire file**, **Selection** and **Continue to end**. Each plays one pass by default. Choose a region and set **Loop passes** to 1–999, or 0 to repeat until you stop. Use the same Play command again to stop.

- **Entire file**, **Selection** and **Visible range** play those spans. **View to end** plays from the left edge of the view to the end of the file.
- **Continue to end** plays from the playhead. **Continue to finish** goes to the finish bracket. If the playhead has reached that edge, it starts at the start bracket. **From selection finish** plays the rest after the far bracket.
- **Up to selection start** or **Up to selection finish** plays the lead-in to that bracket. It uses the bracket preview length.
- **Unselected audio** skips the selection. It uses the view if it contains the whole selection and has room beyond it. In other cases it uses the whole file. **Loop point (audition the join)** plays the end of the selection into its start.
- **Intro, loop selection, end** plays the lead-in once, repeats the marked span, then plays the tail.

### Control the listening output

Open **Controls → Playback Output…** to set listening volume, balance and **Playback channel mode**. Choose **Stereo**, **Mono**, **Left to Both** or **Right to Both** for a stereo sound or mix. Use the last two choices to check one side in either ear. These settings affect what you hear. **Restore Full Volume and Centre Balance** resets both levels.

Use **Controls → Control Window** for a floating waveform transport. If a waveform job gives you a **Cancel processing** button in the header, click it or choose **Controls → Cancel Audio Processing**. Commands that need the edited samples come back when the job ends.

## Use the audio clipboard

Drag over the sound to mark what you want. Click **Copy** in the waveform toolbar or press **Command+C** or **Control+C**. Waveforms and projects share the last audio you copied or cut.

![Cut, Copy and Paste in the waveform toolbar.](images/clipboard-toolbar.png)

### Paste into a waveform

Set the start bracket where you want the copy to go. Choose **Edit → Paste**. Under **Edit → Clipboard Operations**, use **Paste at File Beginning**, **Paste at File End**, **Paste at Selection Finish** or **Paste into New Sound** to choose a different place. For edits within the sound, use these commands:

- **Replace with Clipboard** swaps the marked span for the copy.
- **Overwrite with Clipboard** starts at the start bracket and writes over the same length as the copy.
- **Mix Clipboard** adds the sound to the audio at the start bracket.

AUdit changes the pasted sound to match the file’s sample rate and channels. When you paste all channels, named markers come with the sound. They also follow edits that move time across all channels, such as Reverse. If a moved mark lands on one you left intact, the mark at that spot keeps its name. Edits on just some channels keep the shared marks in place.

### Copy or paste clips on a timeline

Mark a range and select the tracks you want to copy. **Edit → Copy** keeps their clips and gaps. Move the playhead and choose **Edit → Paste**. You can press **Command+V** during play to place the copy where you hear it.

A copy from a waveform becomes one clip on the first selected track, or makes a track in an empty project. If the rates differ, AUdit pauses to convert it and keeps the paste point. Copy from one track to paste its sound into a waveform or use it in Noise Reduction or Censor Tone. The copy includes clip gain, fades, overlaps and gaps. A copy of several tracks stays available for a paste on a timeline.

### Trim the ends or blend a join

**Trim Beginning** cuts what comes before the start bracket. **Trim End** cuts what follows the finish. With just some channels selected, trim leaves silence in those parts. This keeps all channels lined up. **Copy Selection to File** saves the marked time and edit channels in their own file.

To smooth the join after a cut, choose **Edit → Selection → Blend at Bracket…**. Pick **Start**, **Finish** or **Both**. Set the overlap in seconds and choose a linear or equal-power fade. If all channels are selected, each join shortens the file by the amount of overlap. **Start** also works when both brackets sit at the cut.

## Work on one stereo channel

In a stereo waveform, use **Edit channels** above the waveform. On a timeline, use **Edit target**. Pick **Both Channels**, **Left Only** or **Right Only**. The brackets and playhead stay put, and **View → Selection** has the same commands. A sound with more than two channels has a picker for each one.

In the waveform, press **Control+Shift+L** to toggle the left channel or **Control+Shift+R** to toggle the right. Press **Control+Shift+B** to bring back all channels.

![Left Only is selected. The left waveform is bright and the right is dim.](images/stereo-channel.png)

To remove hum on the right side, follow these steps:

1. In a project, click the affected track first. Choose **Right Only**. Mark a spot that has the hum and no sound you want to keep. Choose **Effects → Copy Noise Profile**.
2. Mark the part you want to clean. Use **Command+A** for the full length. Open **Noise Reduction** and choose the clipboard noise profile. Check the target at the top of the effect panel. **Peak Normalise** and **Apply Plug-ins to Selection** use the same channel choice. **Tools → Read Aloud → Read Edit Target** reads the time as well.
3. Turn on **Preview with other channels** to hear the untouched side with the result. In a project, use **Preview with project mix** to hear backing tracks and master effects. Turn it off to hear just the target. Click **Apply** once the preview sounds right.

A repair leaves other clips that use the same source in place. If you select several tracks, Apply changes the marked passage on each affected track in one undo step. The effect panel names the track it measures.

## Find audio, insert silence and audition loops

To find where sound comes in, choose **Controls → Navigate → Find Audio…** and set a level. Click **Find** to move the playhead to the first point on a selected channel that reaches it. Run Find again to go to the next one. To mark every return from silence in a range, select it and choose **View → Markers → Auto Mark…**. AUdit adds a marker after each gap that meets your silence setting and keeps the old named markers.

![Find Audio from Playhead with a threshold of minus 40 and the Find button.](images/find-audio.png)

Use **Tools → Generate → Insert Silence…** to put a gap at the playhead. AUdit selects the new gap. You can do this in an empty sound. Effects need audio in the selection and a channel count they support. Use **Controls → Cancel Audio Processing** to stop a waveform job and keep the last edit.

Use the preview that matches what you want to hear:

- To hear a join before you cut, mark the audio and click **Preview Cut**. You can also press **Option+P** or find it under **Controls → Playback Ranges** or in the waveform context menu. With **Close gap after Cut or Delete** on, you hear the two sides joined. With it off, you hear silence on the affected tracks or channels. The waveform plays the chosen channels once. A project plays the proposed edit in the full mix. The brackets stay put. You need audio on at least one side.
- To hear a loop join, set **Play 1**, **Play 2** or **Play 3** to **Loop point (audition the join)** under **Settings → Transport**. **Unselected audio** plays across a gap. **Intro, loop selection, end** plays the lead-in and tail once, with as many repeats in the middle as you set. Set **Loop passes** to zero to repeat until you stop. Use the same Play command to stop.

**Settings → Transport** has separate controls for the skip step and the bracket preview length. Turn off **Use bracket preview duration on both sides of a cut** to set different times before and after a cut. In **Settings → Editing**, choose a zero-crossing radius and reference channel if you use bracket snapping. The first selected channel is the default. Leave snapping off to keep the frame where you set a bracket.

## Arrange the waveform window

Choose **View → Customise Toolbar** to add, remove or move buttons. The default toolbar has Undo, Redo, both selection brackets, Cut, Copy and Paste. Control-click an effect button to choose one of its presets.

![The Display pane shows where you can place the transport and change the look of the waveform.](images/settings-display.png)

Use **Settings → Display** to stack or overlay channels. Set the time and amplitude rulers, marker colour and per-channel peak or RMS meters. Control-click a meter to switch between peak and RMS or clear peak hold. Save a named layout to keep these choices with the window size and toolbar. Use **Controls → Playback Output…** to change listening volume and balance.

Use **View → Show Selection Controls** and **Show Transport Controls** to show or hide each strip. Both start on. The Selection controls have **Play Selection**, **Preview Cut**, **Selection Ends…**, **Compare Edit…** and, in a waveform, **Draw Preview Range**. The readouts stay in view even if you hide a strip. You can still use the menus and shortcuts.

With VoiceOver, interact with **Selection controls** or **Transport controls**. Rewind, Play or Pause, Stop and Fast Forward are separate buttons.

## Use VoiceOver and customise shortcuts

### Read and hear the current edit

Turn on **Settings → Accessibility → Enable Edit Status readout** to read the edit as text or Braille. Choose **Window → Show Edit Status** or press **Control+Shift+I**. It shows play state, playhead, selection start, finish and length, edit target, last edit and any warnings. Click **Refresh** for the state at that moment, or turn on **Update Edit Status during playback** to follow the sound. **Copy Status** copies the text. Click **Close** or press Escape to go back to the editor.

With VoiceOver, interact with **Full File Overview** to hear the duration, channel format, span on screen, strongest peak and where the sound starts and ends above the activity threshold. The threshold is −60 dBFS by default. Interact with **Waveform Editor** for the playhead, brackets, length, edit channels and peaks in view. Zoom in to check a shorter span. Empty sounds and digital silence have their own readings.

Open **AUdit → Settings → Accessibility** and choose a play state. Turn the events you want to hear on or off. The defaults confirm bracket and delete commands. While paused, VoiceOver reads the new playhead position when you seek. Hold an arrow key to hear the first move and the spot where you let go. Drag in the overview to hear where it lands. Playback starts with announcements off.

Choose seconds or frames, the number of decimal places, and whether marks include a time. Set which fields appear for markers, tracks and channels. Use the move buttons to set their order. **Hear Example** reads a sample. **Hear Announcement Example** uses the events for that play state. **Hear Waveform Example** uses the activity threshold. You can turn on more speech while you hold a seek key. You can also set meter readings per play state and choose how often to hear levels and clipping warnings.

**Tools → Read Aloud** reads edit details such as time and channel levels on demand. In a project, **Read Channel Levels** gives peaks for the master outputs and selected tracks at the playhead. The master reading includes master gain and inserts.

### Find commands and settings

Choose **AUdit → Run Command…** or press **Command+Shift+P**. Search by name or description. Click a row or select it with the arrow keys. Click **Run** or press Return. Escape closes the list. **Pin** moves a match to the top of the search. **Unpin** puts it back in order. Use **Settings → Editing** to choose whether to show unavailable commands and their keys. A command uses the window you opened the list from. Turn hover tips on or off with **Settings → Accessibility → Show help tags**.

Open **Settings…** from the AUdit menu or press **Command+Comma**. Pick a section or search for a control or task, such as “headphones” or “arrows”. Click a result to go to its control. You can see its current and factory values. **Show changed settings** lists your changes. In the open section, **Reset Setting** changes one item and **Reset Section** resets the full section. Project templates, layouts and keys have their own lists.

Try a search for **MP3 target bitrate**. If the current MP3 mode uses a quality setting, AUdit tells you which modes take a bitrate and puts focus on **MP3 mode**. The search keeps your other encoder choices in place. **Show changed settings** lists each field that differs. Reset one field to keep the other values for that format. You can also reset one VoiceOver speech setting at a time.

In **General**, pick what AUdit opens on launch. Choose **Editor** to focus the wave or track lane, or **First available control** to use the window’s tab order. In an empty project, focus starts at **Tracks**. When you return to a window, it keeps its focus. Use General to bring back either the layered-save warning or the VoiceOver shortcut warning.

Use **Display** to set the zoom at open and how the view follows the playhead. Set the overview height, bracket colours and line width, meter floor and peak hold. Named layouts store these choices. When you reopen Settings, it shows the last section you used.

### Assign keys to commands and controls

Open **AUdit → Keyboard Shortcuts…** or the **Shortcuts** pane in Settings. Search by name or key. To bind a button in a sheet or other window, open that window first and click **Refresh Controls**. This works with VoiceOver on or off. Open a context menu to add its actions to the search. Menu names have an **Open Menu** action. You can bind choices in a macOS pop-up and use the key with the pop-up closed.

Use the window name and the action to tell results apart. For example, a key can press a button, focus a field, change a value or run a VoiceOver action. A key for a control works when the control is available. The generic plug-in editor also lists the plug-in’s published controls.

![Keyboard Shortcuts with the search field and Add, Edit and Remove Shortcut buttons called out.](images/settings-shortcuts.png)

1. Search for **Delete Selection** and select it. Click **Add Shortcut…**. Record **D**, then click **Assign**. The row now lists **Backspace, Forward Delete, D**.
2. To change one key, open **Edit Shortcut** and choose it. To remove it, use **Remove Shortcut**. The other keys keep working. You can search for a key name, such as “Forward Delete”.

### Keep a set of keys or solve a clash

Duplicate a preset to name a set of keys, or edit the factory set to make a copy. The assignment sheet lets you use **Record Shortcut** or pick a key and tick its modifiers. The sheet points out a clash. Controls in separate windows or context menus can share a key. A menu and its submenus share one set. Import shows the changes it will make. Export includes the keys for your own controls. Select **Default** to go back to the factory set.

Function keys can run app commands while a text field has focus. Letters and the usual text and navigation keys still go to that field. New, Open, Settings and available menu commands work with no document. You can change or remove **Command+Q**, **Command+H**, **Command+Option+H** and **Command+M**. Each of these factory keys can go back to its own command. Older presets keep that key if they omit the command. AUdit blocks keys macOS keeps for itself. Choose a key as well as any modifiers. If your top row uses media keys, hold **Fn** for a function key, or use **J** and **L** for winding.

To bind a letter or symbol, use **Add Shortcut…** and press it on its own. Or choose it in **Key** with no modifier boxes checked. If Shift or Option types the symbol, record that key and open **Key**. Choose the entry marked **without modifiers** to bind the symbol itself. If you set a key for the exact modifier and letter combination too, that one takes precedence.

To set a pair of keys for **Slow Playback Forward** or **Slow Playback Backward**, pick the first in **Held Key**. Record or pick the second. Hold the first and press the second to play. Release either to pause. Set **Held Key** to **None** for one shortcut that starts slow play until you stop it.

VoiceOver uses Control–Option. If you bind a key with those modifiers, click **Use Anyway** to keep it or **Cancel** to leave the old keys. Select **Don’t ask again** and click **Use Anyway** to skip the warning on this Mac. Use **Manage → Warn About VoiceOver Shortcuts** to bring it back. Import gives the same warning and lists the keys or counts them. If VoiceOver takes a key while you record it, use the **Key** picker and tick the modifiers. VoiceOver or macOS may still take the key in the editor.

## Set up a multitrack recording

For a two-person interview, give each mic its own mono track. Use a stereo track for an instrument with two outputs you want to edit as a pair. Look for **Recording**, **Selection**, **Tracks** and **Mix** in the project window.

1. Plug in the interface and microphones. Open **AUdit → Settings… → Multitrack & Templates**. Choose **Empty project** and **Project sample rate → 48000 Hz** before you create the project. In **Audio Devices & Monitoring**, set **Input monitoring** to your headphone output and channel pair. Set the **Playback** output. Use **Test Left** and **Test Right** to check both sides.
2. Choose **File → New → New Project**. Choose **File → New → Mono Track** twice. An empty project shows **Tracks**. One track shows a lane. With two tracks, each row has controls and a **Track Actions** menu.
3. On the first row, click the settings button or choose **Track Actions → Track Settings…**. Enter “Host” in **Name**. Pick your interface under **Recording → Source**. Set **First channel** and **Channel count** to **1**. Turn on **Arm for recording**. To hear the input, turn on **Monitor input through track effects**. Choose **Done**. If you can see the row’s record button, check that it shows the track is armed.

   The image shows a stereo pair from Mac audio. Choose one channel of your interface for each microphone.

   ![Track Settings with the Recording group highlighted. Source, First channel, Channel count and Arm for recording are visible.](images/track-inspector.png)

4. Name the second track “Guest”. Use the same interface. Set **First channel** to **2** and **Channel count** to **1**. Using channel 1 for both tracks records the same mic twice. For a stereo instrument on inputs 3 and 4, add a **Stereo Track** and choose channel 3 with a count of 2.
5. Choose **Recording → Check Armed Inputs**. Grant mic access if asked. Speak into each mic in turn. Read the peak on its track row. You can also select the track and use **Tools → Read Aloud → Read Channel Levels**. If it clips, turn the gain down on the interface. Track gain acts on the mix. Choose **Finish Input Check**.
6. For a lead-in, set **Settings → Recording → Count-in**, **Tempo** and **Pre-roll (seconds)**. Four beats at 120 BPM give you two seconds. Pre-roll plays as much audio as there is before the start. For text and a log of the take, turn on **Live captions and history while recording** in **Settings → Analysis**. Select the armed track you want AUdit to analyse.
7. Put the playhead where the take should start. An empty project starts at frame zero. For an exact frame, use **Controls → Navigate → Go to Position…**. Click **Record Armed Tracks** or press **F9**. After the count-in, the status changes to **Recording**. AUdit records both inputs at once, each on its own track. Arm the tracks you want to record. Select the tracks you want to edit.
8. Click **Finish Recording** or press **F9** again. AUdit adds the clips to their tracks, marks the take and puts the playhead at its start. Disarm the tracks and play the take. Use **Solo** on each track in turn to check that it has its own microphone. Clear Solo to hear both. Choose **File → Save Project As…** to keep the tracks, routes and mix. Use **Export Audio… → Entire project** to make a listening copy.
9. To use this setup again, enter a unique **Template name** under **Multitrack & Templates**. Choose **Save Current Project as Template**. A project made from the template starts with the same routes and settings. Its tracks are empty and disarmed. Arm the inputs you need for the new take.

### Add an overdub or record a remote guest

- **Overdub to a backing track.** Use **File → Import → Import and Create…** to bring in the backing audio. Add a track and arm just that track. Set the playhead where you want to come in. Set pre-roll if you want to hear the lead-in, then record. The backing plays while AUdit captures the new clip. Overlapping clips on one track can play together. Use a new track to hear each take on its own with Solo.
- **Record a guitar through an effect.** Choose the hardware input, arm the guitar track and turn on monitoring. Add the processor in **Track Effects…**. Use headphones or an isolated output. During **Check Armed Inputs**, choose **Recording → [track and plug-in name] → Open Live Editor…** or **Live Parameters…**. Hear your changes as you make them. The take keeps the dry input. The project uses those settings when you play the take. If you hear two copies of the signal, turn off software monitoring when using direct monitoring on your interface.
- **Record a microphone and a call separately.** Give the mic its own hardware-input track. Start sound in the call app. Choose **Recording → Refresh Inputs** and pick that app as the source for a second track. Pick **Mac audio** to capture all Mac sound. Arm and check both tracks. Grant system-audio access if macOS asks. Hardware inputs support software monitoring. Check that the guest’s feed is separate before recording the interview.
- **Record from two interfaces.** Pick the device and channels for each track in Track Settings. AUdit looks for a rate both devices support, corrects drift on secondary clocks and tries to put the old rates back when you stop. If AUdit reports a clash, check both devices and close other apps that use them as needed. Check each track’s route. If you reconnect a device, choose **Refresh Inputs**.
- **Align repeatable interface latency.** Record a sharp sound against a known event on the timeline. Measure how far the take is off, in frames. In **Settings → Recording → Input timing correction**, pick the device and rate. Enter a positive number for a late take or a negative number for an early take. Press Return to save it. Record a short pass and check the result. The setting applies to that device at that rate. You can still recover the raw take.

### Diagnose a recording

- **Follow the lead-in without sound.** Leave **Settings → Recording → Show recording countdown** on. Read the beats or pre-roll time and wait for **Recording**. Turn on **Show live input warnings** to see problems during a take. Warnings work with captions off.
- **Find a warning after the take.** Choose **Review Recording Warnings** in the waveform or project window. Select a row to read its input, channel and time in the take. **Go to Warning** moves the playhead to the inserted audio while that spot is in the edit. For older takes, open **Recording History…** in the recoverable takes window.
- **Record is unavailable.** Check that the right project is open and finish any running edit. Give each armed track an input in Track Settings. Clear **Lock editing**, turn on **Arm for recording** and choose **Done**. The track name button selects the track for edits.
- **The application is absent from Source.** Play audio in that app and use **Refresh Inputs**. The list shows apps that are making sound. If a saved route says **Unavailable input**, reconnect the device or choose another one.
- **The input meter moves but the headphones are silent.** Check the monitoring device and channel pair in Settings. Check **Monitor input through track effects**, mute, solo, track gain and master gain. Restore or bypass any missing effect on that path. An output dropout can cut the sound in your headphones while the take keeps recording. Stop and listen to the take to check it.
- **The headphones work but the captured level is wrong.** Watch the input meter. Check the preamp and the selected first channel. Playback volume, pan, depth, monitoring effects and master gain affect what you hear. The raw take keeps the input level.
- **A take appears missing.** Check the playhead and solo state. Choose **Recording → Show Recorded Takes** for the recovery folder. To hear and restore inputs, open **Settings → Storage & Recovery → Review Recoverable Takes…**. A take that stops early can still have sound. If you recorded to a different drive, reconnect it and check **Recording folder**.

## Edit clips and mix a project

Click a track lane to move the playhead, or drag across the lane to mark a passage. Shift-click to move the nearer bracket. Double-click a clip to select its range. Right-click or Control-click the lane for actions such as **Split at Playhead**.

The ruler moves the playhead and keeps your brackets and edit target. Turn on **View → Scrub Audio with the Ruler** to hear the audio as you drag. Let go to stop at the new spot. Scrubbing starts off in each project window.

Scroll sideways with two fingers to pan, or pinch to zoom around the pointer. When zoomed in, use **Visible timeline position** under the lanes to pan with a mouse or keyboard. **View → Zoom → Previous Zoom** takes you back to the view before a pan or pinch.

Find track commands under **Tracks** in the project or **Edit → Tracks**. A row’s **Track Actions** menu lets you select, mute, solo, arm or rename that track, or open its settings and effects.

![Two tracks of FM music with clips arranged against the same time ruler and a selection on the FM keys track.](images/timeline.png)

### Set track properties

- Open **Track Settings…** to set the name, **Mute**, **Solo**, **Lock editing**, **Gain (dB)** (−96 to +24), **Pan**, **Depth**, **Track Effects…**, recording source and clips. **Centre** resets pan. **Near** resets depth. Choose **Done** to apply the settings or **Cancel** to discard the pending fields. **Remove Track** removes an unlocked track. **Edit → Undo** reverses a committed track edit.
- To rename one unlocked track, select it and choose **Edit → Tracks → Rename Track…**. Enter a **Track name** and choose **Rename**.
- **Mute or Unmute Selected Tracks**, **Solo or Unsolo Selected Tracks**, and **Arm or Disarm Selected Tracks** act on the selected group. Mute takes tracks out of the mix. Solo plays just the solo tracks. Arming sets which tracks record. **Lock editing** protects clips. You can still select the track and read its clip bounds.

### Split, move and adjust clips

- Put the playhead where you want the cut. Choose **Edit → Tracks → Clips → Split at Playhead** to split clips on the edit-target tracks. From a focused lane, press **Command+K** or use its context menu. If that lane is outside the selection, the lane command splits just that track and keeps your track selection. Split at both ends to edit part of a clip on its own.
- Click a clip on an unlocked track to see trim handles along the bottom and fade diamonds along the top. Zoom in if there isn’t room for the handles. Drag the left trim handle to trim or bring back source audio while keeping the rest of the clip in place. The right trim handle keeps the start in place. Drag a fade diamond inward for a longer fade or outward for a shorter one. Check the outline and frame value before you let go. Press Escape to cancel, or use Undo after letting go. Locked tracks hide these handles.
- Pause or stop playback, then drag the clip by its name to move it. The guide shows the new start frame and any point it snaps to. Either edge can snap to another clip, a marker, the playhead or a bracket. Hold Option while dragging to turn off snapping, and release it to snap again. Drag into another compatible, unlocked lane to move the clip to that track. The outline and label show where the clip will land. Hold the pointer at either edge to scroll. Press Escape to cancel the drag, or use Undo after letting go.
- To move a clip to another track at the same time, use **Edit → Tracks → Clips → Move Clip to Track…**. To line it up by keyboard, select the clip, seek to the target with Go to Position or a seek command, then choose **Edit → Tracks → Clips → Align Clip Start to Playhead**. The playhead and brackets stay in place.
- To set exact values, focus an unlocked lane and seek inside the clip. Choose **Edit → Tracks → Clips → Clip Settings…**. The lane context menu and VoiceOver actions also offer it. You can also choose a row in **Track Settings… → Clips**.

  ![Clip Settings for Intro and melody with gain, timeline and source positions, and fades.](images/clip-inspector.png)

- In **Clip Settings**, use **Timeline start (frames)** to move the clip. Set **Source start (frames)** and **Source finish (frames)** to trim the source. The source range starts at frame zero or later and needs at least one frame. **Fade in (frames)** and **Fade out (frames)** set the fades at the edges. At 48 kHz, 480 frames is 10 ms.

  Use **Gain (dB)** to change the level from −96 to +24 dB before the track effects and fader. Set it to 0 to keep the source level. Other clips that use the same source keep their own settings. Click **Apply** to keep all the changes or **Cancel** to close the sheet. **Edit → Undo** reverses the whole edit.
- To match the left trim handle from the keyboard, change **Source start (frames)** and **Timeline start (frames)** by the same number of frames. For the right trim handle, change **Source finish (frames)** alone. Use **Fade in (frames)** and **Fade out (frames)** for the fades. Assign keys to focus these fields in **Keyboard Shortcuts…**.

### Edit across tracks

Use **Copy**, **Cut**, **Paste** and **Delete Selection** on a group of selected tracks. With both channels targeted, copied clips keep their gain, fades and spacing. If you copy all tracks, the copy includes project markers in the range. This includes an end marker when the marked range reaches the project end.

Put the playhead at the paste point and select the destination tracks. Paste opens a gap on those tracks and maps the copied tracks in project order. AUdit adds tracks for extra lanes. Both projects need the same rate to paste clips between them. For a different rate, export the audio and use **Import and Create…** in the other project.

To cut a false start from several speakers in sync, mark the time. Choose **Edit → All Tracks → Preview Cut in All Tracks** to hear the join. In that menu, choose **Cut in All Tracks** to copy and remove the range, or **Delete in All Tracks** to remove it. Turn on **Close gap after Cut or Delete** to bring later audio forward. Unlock any affected track before cutting. To remove a noise and keep its time slot, use **Edit → Replace → Selection with Silence**.

### Hear and adjust the master mix

In the project’s **Mix → Master Gain**, choose −12, −6, −3, 0, +3 or +6 dB. Choose 0 dB for unity gain. **Master Effects…** changes effects after the track mix. **Recheck Project Plug-ins** checks for missing effects. **Export Mix…** opens project export. The two master meters show left and right output. If either clips, use the track meters to find the source. Lower that gain and listen again.

## Combine two recordings with a crossfade

1. In the incoming waveform, mark and **Copy** the sound to overlap. In the destination waveform, mark the passage it will meet. Both ranges must be long enough for the overlap.
2. Choose **Edit → Clipboard Operations → Crossfade Clipboard…**. Choose **Clipboard placement → After selection** to fade from the destination into the pasted audio. Choose **Before selection** to fade from the clipboard into the destination. Enter **Overlap in seconds** up to the shorter of the two durations. Enter zero to place the sounds end to end.

   ![Crossfade Clipboard sheet with After selection placement, a one-second overlap, an Equal power curve and a Preview button.](images/crossfade.png)

3. Under **Fade curve**, choose **Equal power** to keep the perceived level steady across many unrelated sounds. Choose **Linear** for a straight change in amplitude. Use **Preview** to hear the join and **Stop Preview** to stop. Choose **Apply** to keep it.

To soften a cut you have already made in a waveform, use **Edit → Selection → Blend at Bracket…**. The **Maximum overlap** readout gives the longest blend the two sides can support.

To set the entrances and fades apart from one another, import each sound onto its own project track. Set its start and fades in **Track Settings… → Clips**. Set gain and pan as you listen. Save the project to keep those choices editable.

To fade a cut between two project clips:

1. Pause or stop with the playhead at the join. Select its unlocked track and choose **Both Channels**. Choose **Edit → Tracks → Clips → Crossfade at Cut…**, or use the lane’s context menu or VoiceOver actions. AUdit needs source audio beyond the two clip edges. A gap or an overlap with no clear pair of clips blocks the command.
2. Set **Duration** in **Milliseconds** or **Sample frames**. It starts at 10 ms, or less if the join needs it. Choose **Preview** to hear the linear fade in the mix. The track has to be audible. Use **Stop Preview** to stop listening.
3. Choose **Apply** to keep the fade or **Cancel** to close the sheet. Later audio and other tracks stay in time. **Undo** restores the old join. Assign a key for the command in **Keyboard Shortcuts…**.

You can also open **Crossfade at Cut…** from the crossed lines in a selected clip’s name strip. Choose **Both Channels**. At a join you can fade, click the handle for the usual length. Drag it away from the join to set the length. Press Escape to cancel a drag. Use **Preview**, **Apply** or **Cancel** in the sheet.

## Arrange multiple tracks

### Show track headers and resize lanes

In a project with several tracks, the left column puts each track’s controls beside its audio. To collapse or show it, choose **View → Show Track Headers** or click the sidebar button by the ruler. The selection and **Track Actions** buttons stay in the collapsed row.

Drag the grip below a lane to change its height. Use its context menu to target that track, or focus a lane and use **View → Zoom → Increase Track Height**, **Decrease Track Height** or **Reset Track Height**. VoiceOver can adjust **Height of** for the track.

With VoiceOver, interact with the **Tracks** scroll area and the group named for the track, such as **FM keys track controls**. It contains the selection button, **Track Actions** and the header controls you turned on. Leave the group to reach the waveform and height grip.

### Choose which controls appear in track headers

1. Choose **View → Track Header Controls…**. You can also click the gear by the ruler or use **Track Actions → Track Header Controls…**.
2. Turn **Mute**, **Solo**, **Arm for recording**, **Track Settings** or **Level meter** on or off. All five start on. Changes take effect in expanded headers across project windows. A meter appears when it has a reading. **Settings → Display → Show level meter** also controls playback readings.
3. Choose **Done**. Use **Track Actions** to reach commands with hidden buttons. To hear track readings, select the tracks and choose **Tools → Read Aloud → Read Channel Levels**.

![Track Header Controls with five checkboxes for the inline track buttons and level meter.](images/track-header-controls.png)

### Add tracks and bring in audio

Choose **File → New → Mono Track** or **Stereo Track** to add a track in the current window. If a sound is open, its edited audio becomes the first track at time zero. AUdit keeps its name, selection and playhead. The track list and headers show up when you have two tracks. Undo the first track addition to go back to the waveform.

With playback and recording stopped, drag a file from Finder onto an unlocked lane. Check the file, track and insertion time in the drop preview. Release to import, or drag out of the lane to cancel. In an empty project, drop a file in the editor to make the first track. For keyboard import, select a track, seek to the target and choose **Edit → Tracks → Clips → Import Audio into Track…**.

Under **File → Import**, choose **Import and Create** to put each file on a new track at the playhead. One file fills an empty sound. To replace a whole track from its start, select one destination and choose **Import and Replace**. It keeps the name, mixer settings and effects. Undo reverses either type of import.

### Find clips and choose edit targets

Click a track name in its header to add or remove it from the edit target. Shift-click to select a range of visible tracks. To keep just one, choose **Select Only This Track** in its **Track Actions** menu. With VoiceOver, press **VO+Space** on **Select** followed by the track name. Its value changes between **Selected** and **Unselected**. When you toggle one track, the marked time and other tracks stay as they were.

In **Edit → Tracks**, **Select Previous Track** and **Select Next Track** move focus and selection to the next lane with **Option+Up** or **Option+Down**. Add Shift for **Extend Track Selection Up** or **Extend Track Selection Down**. In a focused lane, press **Option+Space** for **Toggle Focused Track Selection**. Choose **Select Only Focused Track** to target just that lane.

Mark time in a selected lane to keep the group. **Command+A** selects the full duration. **Select All Tracks** also selects tracks in collapsed folders. Choose **Tools → Read Aloud → Read Edit Target** to read the tracks, channels and time they cover. In **Settings → Editing**, use **Select all tracks when opening a project** to set the starting selection for future windows.

To set a key, open **AUdit → Keyboard Shortcuts…**. Search by name for a track, clip, folder or height command. A key used while a context menu is open acts on the row that opened it. Turn on **Settings → Accessibility → Show help tags** to read action descriptions. With VoiceOver, press **VO+Shift+H** for the help tag on the current item.

Choose **Edit → Tracks → Clips → Clips & Markers…**. Type a name, track, folder or status in **Search Clips & Markers**. Set **Show** to clips, markers or both. VoiceOver can also browse the **Clips** and **Markers** rotors when you turn them on in **Settings → Multitrack & Templates**. Browsing keeps the playhead, brackets and track target in place.

![Clips & Markers browser beside the timeline, with a search field and a list of FM project clips.](images/timeline-browser.png)

Select a row and click **Go to Start** to seek, or **Audition** to play the clip or marker. **Select Clip Range** targets that clip’s track and sets both brackets. Use **Clip Settings…** to edit the row’s clip when its track is unlocked. Click **Stop Audition** to stop and **Close Browser** to return to editing.

In **Edit → Tracks → Clips**, choose **Next Clip** or **Previous Clip** to find starts on the focused track. Repeat the command at a shared start to visit each clip in track order. You can browse a locked track and keep the brackets. **Read Clip at Playhead** gives the track name and the bounds of each clip there. In a gap it reads the gap’s bounds. An empty lane has one gap that lasts for the full duration. At the end it reads the last frame position.

**Select Clip Range** sets the brackets to the browsed clip at the playhead, or the frontmost clip there. **Clip Settings…** opens the same clip on an unlocked track and keeps the brackets. Assign keys to these commands in **Keyboard Shortcuts…**.

To hear how a cut affects speech over music:

1. Put speech and music on separate tracks. Select Speech and mark a phrase. Use **Controls → Playback Ranges → Preview Cut** or press **Option+P**. You can also find **Preview Cut** in the track menu or its VoiceOver actions.
2. Listen to the join over the music. The transport shows **Previewing cut** and the editing playhead stays in place. Short caps on the brackets point into the range. Press Space or choose **Stop** to stop. Changing a bracket, track or channel target also stops it.
3. Press Delete to make the cut. **Close gap after Cut or Delete** brings the rest of the speech forward. The music keeps its timing. Turn that setting off to leave a gap of the same length while other tracks play through it.
4. To cut the time from the whole programme, choose **Edit → All Tracks → Preview Cut in All Tracks** first. It includes every channel and keeps your tracks, brackets and undo history. Choose **Edit → All Tracks → Delete in All Tracks** to make that deletion in one step and keep your track selection. You can assign both preview commands in **AUdit → Keyboard Shortcuts…**.

A locked target stops its cut and preview. Choose **Both Channels** for track-level time edits. On one side, you can apply effects, copy or silence sound.

### Move audio, convert channels and organise folders

In **Edit → Tracks**, choose **Move Selection to New Track and Leave Silence**. The passage plays at the same time on a new track below the original, where a gap remains. **Move Selection to New Track and Close Gap** moves later clips on the original track earlier to fill the gap. The moved passage and the other tracks keep their timing, so some clips may play together. Use Undo to put the passage back.

**Split Channels into Two Mono Tracks** makes left and right tracks and pans them to the left and right. **Split Channels into Two Stereo Tracks** puts each side on its own stereo track. The other channel on each track is silent. **Mix Stereo to Mono** averages left and right. Preview before applying to hear any sounds that cancel. **Make Stereo from Mono** copies the mono signal to both sides. You can use either conversion in a single-file waveform.

Use **Edit → Tracks → Folders → Move to New Folder…** to group selected tracks. **Move Tracks to Folder…** moves them into an existing folder or **Outside Folders**. Click a folder name to open or close it. VoiceOver reads its name, state and track count. Use **Folder Actions**, called **Actions for** followed by the folder name in VoiceOver. It offers **New Subfolder…**, **Rename Folder…**, **Move Folder…** and **Select Tracks in Folder**. Folder selection includes tracks in subfolders. Closing the folder keeps those tracks selected.

Use **Track Actions** to mute, solo or arm a track. You can solo or arm more than one track at a time. Open **Track Settings…** from that menu or press **Command+Option+I** in a focused lane. Set the name, input, gain, pan and depth there. Track settings and mixer controls keep the marked passage.

Pan moves the sound from −100% on the left to +100% on the right. For a stereo track, it can move sound from either channel across the stereo field. Type a percentage or use the slider with the keyboard. Click **Centre** to reset pan. Depth goes from 0% near to 100% far. **Near (front)** leaves the sound dry. Moving towards **Far (back)** makes the direct sound quieter, narrower and less bright, and adds short reflections on both sides. Check the result on your speakers or headphones.

**Combine Selected Tracks** replaces the selected tracks with their mix. It keeps the sound of their current gain, position and effects, including effect tails. If mute or solo excludes a track, AUdit identifies it before the mix. Use **Restore Combined Tracks** to get the sources back, even after you save and reopen the project. The master chain acts once on the result.

Choose **File → Export Selected Tracks**. The export window starts at **Selected tracks individually**. Each file starts at project time zero so the files line up. It includes its track gain, position and effects before the master stage, even if you selected a track that mute or solo hides from playback. Set **Channels** to **Match sound**. A mono track exports in mono if both sides match. If the sides differ due to position or effects, it exports in stereo. Use **Selected tracks as a mix** to send the audible selected tracks through the master together.

## Start with a sound or project template

In **Settings → Multitrack & Templates**, set the sample rate and channel count for new sounds, or set the rate for an empty project.

To reuse a project setup, open the project, enter a **Template name** in Settings and choose **Save Current Project as Template**. Pick it under **Starting template**, then choose **File → New → New Project**. The new project keeps the sample rate, track order and channel layouts, folders, inputs, mix and effects. Its tracks start empty and disarmed.

![Multitrack & Templates settings with the New projects group highlighted. It contains Starting template, Project sample rate and Template name.](images/settings-templates.png)

## Record hardware or Mac audio

### Insert a waveform take or record over a selection

1. In a waveform, choose **Controls → Record…**. Pick a source and channel, then click **Start Recording**. Click **Stop and Insert** to place the take at the starting playhead.
2. To record over a passage, mark it first. Choose **Controls → Record in Selection…** or press **Control+F9**. Check **Maximum duration** in the input chooser. After the take, click **Stop and Replace**. If you stop early, the rest of the range keeps its audio.
3. Click **Pause** or **Resume** to stop or start writing. You can also use **Controls → Pause or Resume Recording** (**Control+F7**). **Controls → Stop Recording** (**Control+F8**) ends the take. When live captions are on, click **Set Recording Marker** to add a marker to the take history.

![Record Audio sheet set to Mac audio, showing the channel and stereo pair controls and Start Recording.](images/record-audio.png)

The input meter shows the highest sample since its last update. Use Accessibility settings to choose announcements for recording, pause, resume, stop and clipping.

### Punch in a dictation correction

Choose **Controls → Record Dictation**. On first use, pick a source and channel. The next take uses that input. Choose **Dictation Input** to change it.

While playing, use Record Dictation to stop playback and write over the sound at the point you heard. You can record past the marked range or the end of the file. AUdit changes just the selected channels.

Press Space or choose a playback control to end the take and listen. **Stop Recording** leaves the playhead at the end of the take. To make a correction, go back to the spot and use Record Dictation again. Each take is one undoable edit.

If you close the waveform or choose **Quit AUdit**, AUdit ends the take before the save prompt. If that fails, the waveform stays open with an error. Look for the raw take in **Review Recoverable Takes**. In **Settings → Transport**, you can set the waveform Record button to use dictation. You can assign keys to Record Dictation and Dictation Input.

### Capture several inputs and monitor through effects

Start with an open sound or a new project. Add one track for each source and arm it. For each track, pick a hardware channel or stereo pair, an app that’s playing audio, or the Mac mix. You can use more than one interface in the same take. Allow microphone or system audio access when macOS asks. Check the armed inputs and start recording. Press Record again to finish.

If you close the project window or quit during a take, AUdit finishes recording and adds the clips to their tracks before asking you to save. If you’ve already pressed Stop, AUdit waits for the take to finish. Cancel the save prompt to keep the project and take open. If AUdit can’t finish the take, it leaves the window open and shows an error. **Show Recorded Takes** opens the recording folder in Finder. The default is AUdit’s Recorded Takes folder in Application Support.

Turn on monitoring on a guitar track to hear its effects and record the dry input. Use headphones or an isolated output to avoid feedback. The device, buffer, route and effect delay all affect when you hear the sound.

The monitor mix follows track mute, solo, gain, pan, depth and each insert’s channels. Backing tracks and live inputs share the master gain and effects. While you check inputs or record, open a live effect editor from **Recording**. It changes the effect you hear. The project keeps those changes when you stop.

For interfaces at different rates, AUdit picks a common rate and corrects drift on secondary clocks. When you stop, it asks for the old rates back. A device in use by another app keeps its current rate.

## Start a Quick Recording

1. Choose **Controls → Quick Recording → Recording Presets…**. You can also click **Recording Presets…** in the Quick Recording window. Both open **Settings → Recording**. Choose **New Preset…** and fill in **Name**, **Input**, **First channel** and **Sample rate**. To use two adjacent inputs, turn on **Record stereo pair**. To see an app in the input list, first play sound in it. Choose **Create Preset**.

   ![Recording settings with the Quick Recording group highlighted, including New Preset and the menu bar toggle.](images/settings-recording.png)

2. If you have several presets, choose **Default Quick Record preset**. To change or remove one, select it there and choose **Edit Preset…** or **Delete Preset…**. Deleting a preset keeps its takes.
3. Turn on **Show AUdit Recording in the menu bar**. While AUdit is open, click its status menu and choose **Quick Record**. You can also use the Dock menu or **Controls → Quick Recording → Quick Record**. Grant audio access if asked. It starts its own take with the preset’s input and rate. It starts as soon as the device is ready, with no count-in or pre-roll.

   ![Quick Recording set to the Mac audio preset with Ready status and the Open Latest Take and Quick Record buttons.](images/quick-recording.png)

4. Reopen the status menu to check the name, input, state and time. Use **Pause Recording** or **Resume Recording** to stop or start writing. **Set Recording Marker** marks the last frame. **Stop Recording** ends the take. **Open Recording** shows the same controls and the input peak in a window. You can close that window or switch apps while the take runs.
5. Stop a Quick Recording to open a new sound with the markers you set. The raw take stays under **Recorded Takes**. Use **Open Latest Take** in the status, Dock or **Controls → Quick Recording** menu to open the latest completed take. If AUdit stopped while writing, check what it saved in **Settings → Storage & Recovery → Review Recoverable Takes…**. If you quit AUdit, it finishes the active Quick Recording in the recording folder.

For a document take, **Open Recording** returns to its editor. Waveform and dictation takes offer Pause and Resume. Project takes offer Stop so they stay in time with the backing tracks. Document takes offer **Set Recording Marker** when they have live caption history.

Choose **Quick Recording…** under **Controls → Quick Recording** to show the controls in a window. Assign keys to its actions in **Keyboard Shortcuts…**.

## Audio devices, recording defaults and recovery

### Set listening destinations and input timing

In **Settings → Audio Devices & Monitoring**, choose where to listen to **Playback** and **Input monitoring**. Pick a device and left and right channels for each, or follow the Mac’s output. Click **Test Left** and **Test Right** to check that you hear each side. The readout shows the device’s rate, buffer size and output delay when it reports them. Changing the hardware buffer affects other apps that use that device.

![Audio Devices & Monitoring with separate Playback and Input monitoring device and channel selectors highlighted.](images/settings-devices.png)

Choose whether AUdit can fall back to Mac output if a device goes away. Playback pauses if it loses output. A take can still record dry input if the monitoring output goes away. The fallback takes effect the next time playback or monitoring starts.

In **Recording**, pick the usual inputs and channels for recording and dictation. New tracks can start with the default input and hardware monitoring on. Existing tracks keep their routes.

Set count-in beats and tempo for clicks before a take, or pre-roll to hear the audio leading up to it. Both start off. AUdit prepares permissions, devices and monitoring before the cue. The cue ends and capture starts on the same clock. Stop during the lead-in to cancel the take.

To move a late input earlier, enter a positive timing correction in frames for that device and rate. Press Return to store the value. AUdit keeps the raw take with all its channels in the recording folder.

### Find a take or direct storage to another drive

Set a take-name prefix and recording folder. AUdit saves each take with a date and unique name under **Recorded Takes**. In **Storage & Recovery**, set how much free space a take needs. You can also set how often macOS writes a recovery copy of the document.

Open **Review Recoverable Takes** to see dates, lengths and disk use. Pick a take to play it or show its raw audio in Finder. You can archive a finished take and its routes. Keep all backups or set how long to keep them. On launch or review, AUdit checks archive files against the originals before moving an old backup to the Trash. A take stays in recovery until it has a verified archive.

Small edits stay in memory. When AUdit needs more room, it writes to the Mac’s temporary folder. To use another drive, open **Settings → Storage & Recovery → Scratch folder**, click **Choose…** and pick a folder. If you disconnect the drive, new work uses the Mac’s temporary folder until you reconnect it. Click **Reset** to restore the default.

Opening a large PCM file can require a working copy at the same sample width when the file and scratch folder are on different drives. Use **Recording folder** to choose where AUdit keeps recoverable takes.

### Restore a take to an editable timeline

1. Select a take and choose **Restore to Project…**. You can use audio from a take that stopped early if AUdit can read it. Choose a new or open project.
2. Hear each input. Pick its track, **New track** or **Skip input**. AUdit finds tracks even if you renamed them.
3. Click **Restore**. AUdit puts the inputs in time and applies their offsets. It converts the audio and frame counts to the project rate. When there is no measured start, it uses the saved frame. **Undo** removes the whole restore. The raw take stays in its folder.

## Generate a tone

Open a waveform or choose **File → New → New Sound**. Put the playhead where the tone should start and choose the edit channels. **Tools → Generate → Tone…** inserts at the playhead even when a selection is marked. Set **Duration (seconds)** to a length from one frame to 24 hours. AUdit rounds to the nearest frame. To fill a selection with a tone, choose **Edit → Replace → Selection with Tone…**. The sheet shows how many frames it will fill.

1. For a tuning tone, open **Tools → Generate → Tone…**. Set **Duration (seconds)** to 1 and **Waveform** to **Sine**. Set **Frequency sweep** to **None**, **Frequency (Hz)** to 440 and **Amplitude (dBFS)** to −12. Sine has one frequency. **Triangle** sounds brighter. **Square** has strong odd harmonics. **Sawtooth** has odd and even harmonics.

   ![Generate Tone set to a one-second sine wave at 440 Hz and minus 12 dBFS.](images/tone.png)

2. For a wave with unequal halves, choose **Pulse**. Set **Pulse width (%)** above 0 and below 100. At 50% both halves last the same time. To set each harmonic, choose **Custom harmonics**. Type 1–128 **Harmonic weights** with spaces between them, starting with the fundamental. Zero skips that part. Use at least one nonzero weight. With `1 0.5@90 0.25`, the second harmonic has half weight and a 90-degree phase shift. The third has quarter weight. AUdit skips parts at or above half the sample rate.
3. To sweep up or down, choose **Linear** for equal hertz per second or **Logarithmic** for equal ratios per second. Set **Start frequency (Hz)** and **End frequency (Hz)** above zero and below half the sample rate. Set the end lower than the start for a downward sweep.
4. Set **Starting phase (degrees)** to pick where to start in the wave cycle. Set **Amplitude (dBFS)** from −180 to 0. AUdit gives each target channel the same tone. Choose **Insert** or **Replace** and play the selected sound.

**Insert** selects the tone and shifts later audio on the target channels. AUdit pads shorter channels with silence. **Replace** keeps the time of the audio that follows. **Cancel** closes the sheet. **Edit → Undo** reverses the edit. Set your defaults in **AUdit → Settings… → Generators → Tone**.

## Generate noise

In a waveform, put the playhead where the noise should start. Choose the edit channels. For an insert, set **Duration (seconds)** from one frame to 24 hours. To fill a marked range, choose **Edit → Replace → Selection with Noise…**. The sheet shows its length.

1. To insert, choose **Tools → Generate → Noise…**. Pick **Noise colour**. **White** gives about the same power per hertz. **Pink** spreads power more evenly by octave. **Brown** has more bass. **Blue** and **Violet** put more weight on high frequencies, with Violet the brighter of the two.

   ![Generate Noise set to one second of white noise, with controls for distribution, cutoffs, seed, channel signals and peak level.](images/noise.png)

2. To set the shape by hand, pick **Custom spectrum**. Enter 2–128 **Spectrum points** in ascending order, such as `100@-12 1000@0`. Use a frequency above zero and no higher than half the sample rate. Set each gain from −100 to +30 dB. **Low cutoff (Hz)** and **High cutoff (Hz)** set a band for any colour. You can set the low edge to zero. A blank high edge uses half the sample rate.
3. Under **Source distribution**, choose uniform samples or a Gaussian source with more values near the middle. Set **Peak level (dBFS)** from −180 to 0. For two or more target channels, choose **Channel signals → Identical** to share one signal. Choose **Independent** to give each channel its own noise.
4. To generate the same noise again, enter a nonnegative whole number in **Random seed**. The field accepts 64-bit integers. Use that number with the same length, rate, channels and settings to repeat the sample, for example to compare two filters on the same noise. Leave the field blank for new noise each time. Choose **Insert** or **Replace** and play the selection to check it.

An insert shifts only the target channels and pads shorter ones at the end. Use **Edit → Undo** to reverse the edit. Set your defaults in **AUdit → Settings… → Generators → Noise**.

## Insert silence

Click the spot where the pause should start. Choose **Tools → Generate → Insert Silence…**. Set **Duration in seconds**. The field starts at 1. Click **Insert**. AUdit adds silence to all channels and selects it.

![Insert Silence at Playhead with the duration set to one second and Insert ready.](images/insert-silence.png)

To mute a cough and keep its place, mark it and choose **Edit → Replace → Selection with Silence**. This keeps the duration and silences the target channels.

Set the starting duration in **AUdit → Settings… → Generators → Silence**. **Edit → Undo** removes an inserted pause.

## Generate text to speech

1. Open a waveform or choose **File → New → New Sound**. Put the playhead at the first word’s time and pick the edit channels. Choose **Tools → Generate → Text to Speech…**. The sheet shows the channels and insert time.
2. Type or paste into **Text to speak**, or choose **Open Text File…**. AUdit reads plain text, RTF, Word DOC or DOCX, HTML and Markdown. Check the words and edit them in the text field. With a draft in place, choose **Replace Text** to use the file or **Keep Current Text** to keep the draft. Press Command+Z in the text field to undo a replacement.

   ![Text to Speech sheet showing the script field, Open Text File, and controls for voice, speaking rate, pitch, intonation, volume and punctuation.](images/speech-generator.png)

3. Choose **Voice**. **System default** lets macOS pick the voice. Named voices show their language and may say Enhanced or Premium. Open **Manage System Voices…** to get more. Siri voices appear if macOS shares them with the app. If you see **Selected voice unavailable**, choose **System default** or another installed voice so you can preview and insert.
4. Use the sliders for **Speaking rate**, **Pitch** and **Volume**. The factory rate is halfway up the slider (50%). Pitch starts at 1.00× and ranges from 0.50× to 2.00×. Volume runs from silent (0%) to full level (100%). Under **Intonation**, **Natural** keeps the voice’s own inflection. **Rising phrase endings** lifts the pitch before a pause or at the end. **Falling phrase endings** lowers it there. AUdit bends the last part of each phrase and keeps the pauses. Use **Preview** to compare one sentence.
5. Choose **Punctuation**. **Speak none** gives the voice your text as typed. A comma can still make the voice pause. **Speak all** reads the English names of the marks, even in words or numbers. **Speak some** reads marks in your **Punctuation list** and leaves the rest to the voice. With either **Speak all** or **Speak some**, turn on **Use punctuation for phrasing** to let the marks also guide the phrase.
6. Choose **Preview** to hear the start. The default is 240 characters. Set **Preview length (characters)** in **AUdit → Settings… → Generators → Text to Speech** to change it. **Stop Preview** stops the sound. Click **Insert** to speak the whole script. Use **Stop Generating** to return to your draft. Some voices finish their current short phrase before you can use the generator again. When AUdit finishes, the sheet closes and the new speech is selected. Play it to check it, or use **Edit → Undo** to remove it.

AUdit adds speech at the playhead and keeps the marked audio. It converts the speech to the document rate and copies it to each target channel. If you target one side of a stereo file, later audio on that side moves. The other side keeps its time.

### Download a voice

Choose **Manage System Voices…** under **Voice** in the sheet or in **AUdit → Settings… → Generators → Text to Speech**. In **System Settings → Accessibility → Read & Speak**, click the **Info** button by **System voice**. Pick a language and select a voice to download. Click **Play** to hear a sample. If AUdit shows directions instead, click **Open System Settings** and follow that path.

When the download ends, go back to AUdit and choose the new voice in **Voice**. Your Mac can keep its usual voice while you use a different one for the script. [Apple’s guide to downloading voices](https://support.apple.com/en-gb/guide/mac-help/mchlp2290/mac)

### Choose which marks to speak

Type “Wait, listen” and choose **Speak all**. With **Use punctuation for phrasing** off, you hear “Wait comma listen” in one run. Turn it on to hear a pause after “Wait” before the voice says “comma”. A question mark can shape the question before the voice reads its name. AUdit names a comma or full stop between digits without a phrase break. The pause and pitch depend on the voice. Preview your line with the box off and on.

Choose **Speak some**, then **Punctuation Lists…**. The starting custom list says “comma”, “full stop” and “left bracket” for those marks. To read both brackets in `[intro]`, choose **Add Entry…**. Type `]` in **Punctuation** and “right bracket” in **Speak as**, then click **Add**. You can put up to sixteen marks in a row in one entry, such as `...` for “ellipsis”. AUdit uses the longest match.

Select a row in **Punctuation entries**. Choose **Edit Entry…** and **Save** to change it, or **Remove Entry** to remove it. Choose **Done** to use the list as it is. A list for one insert can stay unnamed.

To keep a list, fill in **Preset name** and click **Save New Preset**. Pick it from **Punctuation list** to load it. After an edit or name change, click **Update Preset**. To remove it, choose **Delete Preset…** and confirm with **Delete**. The entries stay in your custom list.

### Set defaults and work from the keyboard

Open **AUdit → Settings… → Generators → Text to Speech** to set defaults for the voice, rate, pitch, intonation, volume and punctuation. **Use punctuation for phrasing** sets the start state for any list in a new script. **Punctuation Lists…** opens the same library in Settings and the generator.

In **Preview length (characters)**, enter a whole number of 1 or more. The next preview uses it even if the sheet is open. AUdit skips white space at the start. It counts script characters before it adds the names of marks. A short script plays in full. **Insert** uses the full script.

With keyboard navigation on, use Tab and Shift+Tab to move between controls. Return adds a line in **Text to speak**. With VoiceOver, interact with the text area to edit or with the punctuation table to pick a row. The sliders read their values. To set a shortcut for the sheet, look up **Generate Text to Speech…** in **AUdit → Keyboard Shortcuts…**.

## Apply and compare effects

Mark the passage and pick the channels you want to change. In a project, choose the tracks too. Open an effect and check **Apply to**. The sheet names the track you’re measuring, and AUdit uses the same settings on every valid target.

An empty range or locked track can block an effect. Check that the channel count fits the effect. A two-channel effect needs a stereo target. In a project, Copy Noise Profile needs one selected track. Playback Rate and Resample need the full waveform and all channels. If you have marked a part or one side, choose **Select All and Continue**.

![Change Volume on both channels with gain set to minus 3 dB and the audition buttons highlighted.](images/change-volume.png)

- Choose **Preview** to hear the result or **Play Original** to hear the source. **Switch A/B** keeps the preview at the same time as you switch. Use **Stop Preview** or **Stop Original** to stop. If you change a setting while you listen, AUdit updates the preview.
- Choose **Measure A/B** to compare duration, peak and RMS for each channel. When the audio supports the measurement, AUdit also shows integrated loudness. The readings use the preview and context settings and come from the unadjusted levels. Turn on **Match preview loudness** to hear the two versions at a similar level. AUdit uses integrated loudness or RMS and checks peak headroom. When you click **Apply**, AUdit uses the effect’s own gain.
- When you edit one side, use **Preview with other channels** to hear the rest at its source time, even during the tail. In a project, turn on **Preview with project mix** to hear the other tracks too.
- In **Settings → Effects & Plug-ins**, set the preview length (eight seconds at first), start (selection start, playhead or end) and loop. Some effects need to read the full range, follow a curve, change its length or make a tail before a short preview can play.
- Scroll to see all the controls. Move a slider or type a number in its field. Sliders with a wide range use the same space for each frequency ratio. This gives you more room to set low frequencies. Use pop-ups and checkboxes to pick a mode and show its fields. **Apply** makes one undoable edit. **Cancel** closes the sheet. To stop a waveform render, use **Controls → Cancel Audio Processing** when available.
- Pick a saved setting in **Presets**. **Default**, where shown, loads the named factory preset. **Reset Parameters** restores starting values. Enter a **Preset name** and choose **Save Preset** to store its values and curves. **Remove Preset** removes one you saved. In Settings, choose last applied values, factory values or a named preset as the start for each effect. A waveform toolbar effect button’s context menu can open a preset.

### Change Volume, Peak Normalise and Noise Reduction

**Change Volume…** raises or lowers all target samples by the same gain, from −60 to +24 dB. **Amplitude** shows the same change as a percentage. About −6.02 dB halves amplitude, +6.02 dB doubles it and 0 dB keeps it. After a boost, preview a loud passage and check the peaks.

**Peak Normalise…** shows the largest sample magnitude in **Highest sample peak**. Set **Peak target (dBFS)** from −36 to 0. Use −1 to leave 1 dB of sample headroom. Linked channels get the same gain and keep their balance. **Normalise each channel independently** brings each channel’s own peak to the target. Expand **Peak ranking by channel** to see each channel’s peak and its first peak time. Use **Copy Time** or **Copy Maximum** from the row.

**Noise Reduction…** finds a noise level for each part of the spectrum and takes it out of the sound. For steady hiss, mark a short sample of the room with no speech. Choose **Effects → Copy Noise Profile**. Then mark the part to clean and open **Noise Reduction…**. You can copy from another waveform. An ordinary audio copy can also supply the reference.

Set **Noise profile** to match the sound.

- **Clipboard** uses the sound you copied. The next copy takes its place.
- **Current spectrum** reads one window in the passage. Use **Analysis position in selection (%)** to place the window over noise alone.
- **Moving average** tracks changes in the background. Set **Averaging time (s)** from 0.01 to 10. A long time lags behind fast changes.
- **Custom shape** uses a curve of **Noise level (dBFS)**. Turn on **Limit spectral peaks to the shape** to cap peaks at that curve. You can type its points as described below.

Set **Noise profile scale (%)** from 0 to 400. Start low. Check that words stay clear. **FFT window (samples)** and **Window overlap** set the frequency detail and the time between measurements.

In subtraction modes, **Maximum attenuation (dB)** caps the cut per frequency. It ranges from 0 to 80 and starts at about 32 dB. **Spectral recovery (ms)** sets how fast the gain comes back when the cut eases. Set 0 to bring it back at once, or set up to 500 ms. Try a short recovery when the effect leaves brief tones in steady hiss.

With several target channels, **Link channel attenuation** uses one gain per frequency to keep the balance. In subtraction, the least cut wins among channels with sound at that frequency. Peak limiting uses the strongest cut to enforce the curve in all channels. Channels start out independent.

Choose **Play Removed Noise** to check whether the effect takes out speech or music. Turn on **Output the removed noise** to write that sound with **Apply**. The other audition then reads **Play Reduced Audio**. Leave **Output the removed noise** off to keep the cleaned sound.

### Edit curves and inspect measurements

Use the graph to add or drag points. You can also pick a numbered **Point** and type its two values. **Shape Volume**, **Stereo Pan** and **Doppler** place points from 0% to 100% of the time range. **Dynamics** maps signed input to signed output. **Spectrum Filter** and custom **Noise Reduction** use a log scale for frequency.

Keep the points in order from left to right. **Add Point** inserts one between its neighbours. Choose **Remove Point** to remove the current one where allowed. Keep at least two. Time and signed-amplitude curves have fixed ends. On spectral curves, open **Graph range** and set **Minimum (dB)** and **Maximum (dB)** to change the view. VoiceOver calls them **Minimum displayed level** and **Maximum displayed level**. Use **Reset Invalid Curve** if stored points cannot be read.

Expand **Inspect Input Spectrum** in Noise Reduction, Spectrum Filter, Multiband Compressor or Parametric EQ. Pick **Analysis channel** if there is more than one. Set **Analysis position (%)** and enter **Measure frequency (Hz)**. Read the closest FFT bin’s level and frequency. In Current spectrum noise mode, the noise profile position sets the window.

Choose an FFT window of 256, 512, 1,024, 2,048, 4,096, 8,192 or 16,384 samples. A large window tells close frequencies apart and covers more time. Choose an overlap of 50%, 75%, 87.5% or 93.75%. A larger overlap takes more readings over the same time.

In Equalizer or Parametric EQ, open **Inspect EQ Gain**. Enter **Measure at (Hz)** up to half the sample rate to read the expected gain. To check the real audio, open **Compare EQ Bands in Audio**. Choose the **Comparison channel** and **Window position in selection (%)**. The readout shows the time range and the change in energy by band. It flags very quiet bands below the measurement floor. In Fade In and Fade Out, **Inspect Fade Gain** gives the frame and gain in percent at the chosen spot.

## More Effects

Open **Effects → More Effects** after you mark the sound. Use **Preview** to check your changes before you apply them.

- **Fade In** and **Fade Out** move from **Start level (dB)** to **End level (dB)**. Both fields run from −160 to +24. At first, Fade In goes from silence to unity. Fade Out does the reverse. Under **Interpolation → Linear amplitude**, the sample gain changes by the same amount per frame. **Linear decibels** uses equal steps in dB. For a six-second fade out, mark the last six seconds and open Fade Out.

  ![Fade In with the start level set to minus 160 dB and the end level at 0 dB.](images/fade-in.png)

- **Invert** flips the polarity of each target channel. To fix one side of a stereo sound, target that side first. **Reverse** plays the marked samples back to front. Both effects have preview and apply controls and no number fields.
- **Remove DC Offset** takes out each channel’s average value to centre its waveform at zero. Set **Track changes over (s, zero for whole selection)** to 0 for one correction, or up to 60 seconds to follow changes in bias.
- **Low-pass Filter** cuts sound above **Cutoff (Hz)**. **High-pass Filter** cuts below it. The cutoff is 3 dB down. Set it from 20 to 20,000 Hz, below half the sample rate. Choose a **Filter slope** of 6, 12, 24, 48, 60 or 120 dB per octave. Turn on **Use second-order cascade filters** to set **Filter stages** from 1 to 20. More stages make a steeper edge. **Sweep cutoff over selection** moves from the cutoff to **Final cutoff (Hz)**. To cut rumble, try a high-pass cutoff from 60 to 100 Hz. Listen for any loss of body in the voice.
- **Noise Gate** turns down sound below **Threshold (dBFS)** (−80 to 0). **Open time (ms)** sets how fast full level returns. **Close time (ms)** sets how fast the cut takes hold. Set **Hysteresis (dB)** from 0 to 24. It lets the signal drop further before the gate closes. At 0 the gate opens and closes at the same level. **Maximum reduction (%)** sets the cut when closed. At 100% the gate can go silent. Use **Ignore sounds shorter than (ms)** to stop brief spikes from opening it. **Ignore silence shorter than (ms)** keeps it open through short gaps. Set the threshold between room noise and the quietest sounds in a word. Listen to word starts and ends.
- **Compressor** cuts level above **Threshold (dBFS)** (−80 to 0). Set **Compression ratio** from 1 to 100. At 4:1, a rise of 4 dB above threshold gives about 1 dB at the output once the detector settles. **Knee (dB)** softens the change as the signal crosses the threshold. Set up to 24 dB, or 0 for a hard knee. **Detector → Peak** is the default and follows peaks. **RMS** follows average signal energy. **Attack (ms)** (0.1–500) sets how fast the gain reacts. **Release (ms)** (1–5,000) sets how fast it comes back. The loudest channel sets the gain for all, unless you turn on **Process channels independently**. **Output gain (dB)** goes from −24 to +24 and starts at 0. **Processed mix (%)** starts at 100%. Lower it to blend in the source.
- **Echo** adds delayed repeats. Under **Delay timing**, choose **Milliseconds** for a **Delay (ms)** of 10 to 1,500. Choose **Tempo** to set **Tempo (BPM)** from 20 to 400 (120 at first) and **Note length** from a sixteenth to a whole note. The list includes dotted and triplet notes and starts at a quarter note. Set **Echo level (%)** for the repeats and **Source level (%)** for the direct sound. Both run from 0 to 200. Source starts at 100. Set **Feedback (%)** from −99 to +99 to feed the delay back into itself. A negative value flips its polarity. **Number of echoes** sets 1–128 repeats. The usual mode gives one echo at zero feedback. **Apply echo level to each successive repeat** compounds the level at each tap and uses feedback for decay. **Alternate stereo channels** sends repeats across the two sides. **Generate tail** gives the echoes time to ring out. Leave it off to keep the marked duration.
- **Reverb** adds reflections. Set their level with **Amount (%)** and the direct sound with **Source level (%)** (0–200, starts at 100). Set **Reverb time (s)** from 0.05 to 20 seconds for the decay. **Pre-delay (ms)** sets the pause before the first reflections. It goes up to 500 ms and starts at 0. **Delay scale (%)** changes the space between delays, from 10 to 400. Higher values can sound like a larger room. **High-frequency damping (Hz)** sets where the repeated sound gets darker (500–20,000 Hz, starts at 6,000). For stereo, **Stereo width (%)** goes from mono at 0 to wide at 150. It starts at 100. **Generate tail** adds time for the decay and starts off. On a long range, set the preview to start at the end to hear the tail.
- **Stereo Pan** applies a **Balance (%)** curve to each pair of selected channels. Use −100 for left, 0 for centre and +100 for right. **Change volume only** lowers the opposite side. Clear it to mix some of the opposite side into the chosen channel. Expand **Show Input Balance**. Choose a **Stereo pair** when offered and move **Measure balance at position** to check the source balance.
- **Reduce Centre** cuts what left and right share, such as a vocal in the middle. Set **Amount (%)** for the basic cut. **Mix cancellation with bandstop-filtered stereo** adds the filtered original at **Bandstop gain (dB)** to the stereo difference at **Cancellation gain (dB)**. **Bandstop from (Hz)** and **Bandstop to (Hz)** set which part of the source it cuts. At an upper edge of half the sample rate, the filtered sound keeps only the frequencies below the lower edge. The effect can also change drums, bass and other sounds in the centre. Preview a sound you know.

## Volume, filters and stereo effects

### Effects → Volume

- **Auto Gain** follows changes in level. Set **Target peak (dBFS)** from −36 to 0. **Maximum gain (dB)** limits the boost from 0 to 60. **Response time (ms)** sets how fast the gain changes. **Peak update interval (ms, zero for continuous)** sets the measurement period. Use 0 to follow the signal at all times. **Ignore levels below (dBFS)** keeps very quiet sound from driving the gain up. While previewing, expand **Preview gain by channel** to see the measured gain. Try a small cap on the gain in an interview so the room tone stays low.
- **Shape Volume** uses a curve across the marked time. Select a point and enter **Position (%)** and **Gain (dB)** (−160 to +24). Choose **Linear amplitude** or **Linear decibels** under **Interpolation**. To turn down a laugh, set a point at 0 dB on each side. Add points at the start and end of the loud part and lower them. Preview both edges.
- **Match Volume** uses **RMS target (dBFS)**. RMS measures the average energy of the samples. Use **Measure RMS** to read it. **Loudness** measures with frequency weights and gates. Set **Integrated loudness target (LUFS)**. **Measure Loudness and Range** reads integrated loudness and range if there is enough sound. Loudness needs at least 400 ms of audio to apply. Both effects take targets from −60 to 0. Expand **Channel readings and predicted peaks** to check each channel at the chosen gain.
- In both matching effects, set **Maximum sample peak (dBFS)** from −24 to 0. Under **Peak handling**, choose **Reduce gain to stay below ceiling** if headroom matters most. You may end up below the target loudness. **Allow peaks above ceiling** uses the full gain. **Abort if ceiling is exceeded** leaves the sound as it was if the gain would exceed the ceiling. The ceiling measures sample peaks. To match speakers, measure each and apply the same loudness target with headroom. Then listen to the join.

### Effects → Filter and Effects → Trim

- **Equalizer** cuts or boosts bands. Choose **Equalizer layout**. Ten bands use 31, 62, 125, 250, 500, 1,000, 2,000, 4,000, 8,000 and 16,000 Hz, each with ±18 dB of gain. Seven bands use 60, 150, 400, 1,000, 2,400, 6,000 and 15,000 Hz, each from −48 to +24 dB. **Master gain (dB)** sets the level of the whole result. For a boomy voice, cut one low band a little. Use Switch A/B with matched loudness before you change another band.

  ![Equalizer with Ten bands selected and controls for inspecting gain and comparing frequency bands.](images/equalizer.png)

- **Parametric EQ** lets you place 1–40 bands. Set **Number of EQ bands**. Turn on the bands to use and pick each band’s **type**. **Bell** is the default type. It boosts or cuts around the chosen frequency. **Low shelf** and **High shelf** boost or cut one side. Set **shelf slope** from 0.1 for a gentler slope to 1 for the steepest and default slope. **Low cut** and **High cut** cut one side. Their **Q** controls resonance near the cutoff. **Notch** removes a narrow band.

  For Bell and Notch, choose **Q** or **Bandwidth in Hz** under **Band width units**. A higher Q gives a narrower band. More hertz give a wider one. Keep the width below half the sample rate. Bell and shelf bands have **gain (dB)**. Set **Output gain (dB)** for the full result from −60 to +24 (starts at 0). For a ringing tone, put a Notch at its measured frequency. Use the EQ readouts to check the cut.
- **Bandpass** keeps sound in a band and cuts the rest. **Bandstop** cuts the sound in the band. Set **Centre frequency (Hz)** and **Q** to place and size it. To set the edges, turn on **Set lower and upper frequencies**. Enter **Lower frequency (Hz)** then **Upper frequency (Hz)**. These edges are 3 dB down. Keep them below half the sample rate. Set **Filter stages** from 1 to 15 for steeper edges. **Sweep frequency range** adds **Final lower frequency (Hz)** and **Final upper frequency (Hz)**. The band moves from the first pair to the last across the range.
- **Spectrum Filter** uses **Frequency (Hz)** and **Gain (dB)** points, with gain from −100 to +30. **Master gain (dB)** shifts the full curve. **FFT window (samples)** and **Window overlap** set the analysis detail. To change the curve as audio plays, turn on **Change filter shape over time**. Choose a **Filter keyframe** and edit its curve. **Add Keyframe** puts one between its neighbours. **Keyframe position (%)** moves a keyframe between the ends. **Remove Keyframe** removes it. Start and end stay at 0% and 100%. Use **Reset Invalid Keyframes** if the saved data cannot be used.
- **Pop/Click** uses nearby samples to fix short spikes. **Impulse threshold (dBFS)** (−100 to −3) sets how far the spike must be from its neighbours. **Tolerance (%)** (100–10,000) compares the spike with nearby changes. A lower value can fix smaller spikes and can change sharp notes. Mark a short test, use A/B, then treat more of the sound if words and sharp notes stay clear.
- **Smoother** averages each sample with its neighbours. Set **Samples on each side** from 1 to 128. Turn on **Set exact filter length** to set **Filter length (samples)** from 1 to 256. A longer span takes out more high-frequency detail. **Output gain (dB)** sets the level after the filter.
- **Silence Reduction** makes quiet gaps shorter. Set **Silence threshold (dBFS)** from −100 to −10. **Minimum silence (s)** (0.001–30) sets which gaps to change. **Maximum silence to keep (s)** (0–10) caps the part to keep. **Silence to retain (%)** caps it as a share of the gap. The smaller cap wins. Under **Join reduced silences**, choose **Short crossfade** (up to 100 ms), **Full crossfade** across the silence you keep or **Direct join**. For gaps of at least one second, try 1, 0.4 and 100% to keep up to 0.4 seconds. Preview a breath and a pause you meant to leave.
- **Effects → Trim → Trim Silence** takes quiet sound off the edges of the marked range. Set **Silence threshold (dBFS)**. Under **Trim edges → Both**, **Leading only** or **Trailing only**, choose which ends to trim. Set **Padding to retain at each end (s)** from 0 to 10. A low threshold and a little padding can keep a soft first sound or a reverb tail. Trim keeps pauses in the middle.

### Effects → Stereo

- **Channel Mixer** has four routes from −100 to +100%. **Left input to left output** and **Right input to right output** pass each side at 100% by default. **Right input to left output** and **Left input to right output** mix across. Set 0 to mute a route or a negative value to flip its polarity. To swap the sides, set both straight routes to 0 and both cross routes to 100. To put the same mono mix on both sides, set each route to 50. The result stays stereo.
- **Stereo Center** changes the shared sound with **Centre gain (dB)**. **Left side gain (dB)** and **Right side gain (dB)** change the sounds split off from the centre. Set **From (Hz)** below **To (Hz)**. The FFT window and overlap set frequency detail. Try lowering the centre in the speech band and listen to the change in both voice and music.
- **MaxMatch** matches left and right RMS where both have sound. It then raises or lowers their shared peak to full scale. A silent side stays silent. There are no settings. Use Change Volume or Peak Normalise after it to leave headroom.

## Processing effects

Mark the passage, then choose **Effects → Processing**. Effects with controls can have presets.

### Level and channel processing

- **Dynamics** uses a curve to map input samples to output samples. Set **Input amplitude (%)** and **Output amplitude (%)** from −100 to +100 at each point. A straight diagonal passes the sound as it is. Flatten the outside parts to soften peaks. Keep zero input at zero output to avoid a DC offset.
- **Compressor/Expander** has four **Mode** choices. **Ratio above threshold** acts on sound above **Threshold (dBFS)**. Set **Ratio (below 1 expands)** from 0.25 to 20. It uses Compressor’s **Knee (dB)** and **Detector** options. **Multiply loud audio** and **Multiply quiet audio** apply **Threshold multiplier (dB)** to the chosen side of the threshold. In those two modes, use **Anticipate attack** to look ahead and **Smooth gain changes** for softer transitions.

  In all three modes, set **Attack (ms)** and **Release (ms)** for the timing. **Output gain (dB)** sets the level of the processed sound. Use **Processed mix (%)** to blend in the original. **Sample peak limiter** caps samples at **Threshold (dBFS)**. **Release (ms)** sets the recovery. Set 0 to update the gain at each frame. The **Hard limit at -6dB** preset caps peaks at −6 dBFS. In any mode, use **Process channels independently** for separate gain per channel. Keep them linked to hold their balance.
- **Multiband Compressor** splits the sound. Set **Number of bands** to **Three** or **Four**. A crossover divides two bands. Enter **Lower crossover (Hz)**, **Middle crossover (Hz)** and, for four bands, **Upper crossover (Hz)** in ascending order. **Synchronize band settings** copies changes to the same controls in other bands. **Process channels independently** separates their detectors. Set **Shared attack (ms)** and **Shared release (ms)** to time all bands. Turn on **Individual band timing** to set each one. **Processed mix (%)** starts at 100%. Lower it to keep more of the input dynamics at the same crossover phase.

  Each **band processing** switch can bypass its band. Under **Mode**, compress loud sounds, expand quiet sounds, limit peaks or gate quiet sounds. Set **Threshold (dBFS)** for the point at which it acts. **Ratio** sets how much it compresses or expands. **Knee (dB)** softens the change and **Gain (dB)** sets that band’s output. **Attack** and **Release** set detector timing. To even out bass and keep consonants clear, process the low band, bypass the rest and compare with the source.
- **Multichannel Mixer** sets a percentage for each **Input n to output m** route. At first, each input goes to its own output. Each output sums its routes. Set a route to zero to mute it or use a negative value to flip its polarity. To send input 1 to outputs 1 and 2, set both its routes to the same level. Clear routes you do not need. Check the peaks when you sum several signals.
- **Offset** adds a fixed value to each sample. Set **Shift (% of full scale)** from −100% to +100% for all channels. Turn on **Set each channel independently** for separate shifts. **Scan Offset** measures each channel’s mean and fills in an equal shift in the other direction. Check the fields. Then preview and apply.
- **Interpolate** draws a straight line from the first frame to the last in each selected channel. It has no settings. To fix one bad sample, select it with one good frame at each end. Preview and apply. All detail between the ends of the range will be replaced.

### Time, pitch and rate

- **Playback Rate** changes the rate used to play the same samples. Set **Interpret samples at (Hz)** from 8,000 to 384,000. A higher rate plays them faster and at a higher pitch. Use it to fix a file with the wrong rate.
- **Resample** sets a new **Output sample rate (Hz)** from 8,000 to 384,000. It works out new samples to keep the timing and pitch. Both effects change the whole waveform. To set a rate just for export, use **Encoder Settings…**.
- **Pitch** offers **Semitones and cents** or **Percentage** under **Set pitch by**. Set **Pitch shift (semitones)** from −24 to +24 and **Fine tune (cents)** from −100 to +100. There are 100 cents in a semitone. For a ratio, set **Pitch scale (%)** from 25 to 400. At 200 the pitch doubles. Turn on **Preserve tempo** to hold the length. With it on, **Use adjustable FFT synthesis** shows the FFT window and overlap. With Preserve tempo off, the length also changes.

  ![Pitch effect with Preserve tempo checked and a semitone shift and fine tuning available.](images/pitch.png)

- **Time** changes tempo or length. Use **Set tempo by → Percentage** for **Tempo (% of original)** from 25 to 400. At 200 it plays twice as fast. Choose **Target duration** to set **Target duration (s)**. Choose **Tempo in BPM** to enter **Original tempo (BPM)** and **New tempo (BPM)**.

  Turn off **Preserve pitch** to change pitch and speed together. With it on, **Time-stretch algorithm → Apple time-pitch** uses the system effect. **Similarity** matches overlapping pieces of waveform. **Similarity window (ms)** sets the piece’s length. **Similarity search (ms)** sets how far to look for a match, and **Similarity overlap (%)** sets how much the pieces share. **Frequency-domain** uses the FFT window and overlap. **Oscillator synthesis** changes how the effect rebuilds phase. **Separate transients, noise and tonal components** handles those parts on their own. For a big change, listen to speech and sharp beats before you apply it.
- **Doppler** changes pitch and speed together over time. Set each **Position (%)** in the source and **Speed (%)** from 25 to 200. A speed above 100 raises pitch and takes less time to play those samples. To hear an approach and retreat, start fast and finish slow. The new length can differ from the source.

### Voice, modulation and spectral effects

- **Voice Over** mixes the clipboard with the marked background. Copy the speech and mark the background where the voice should start. Open the effect. **Background level under voice (dB)** sets how far the music drops. **Foreground gain (dB)** sets the voice level. **Foreground silence threshold (dBFS)** helps tell a word from room tone. **Fade background down (s)** and **Fade background up (s)** set the ramps. **Silence allowed (s)** keeps the music down during short gaps. If the voice runs longer, the result grows to fit. Use separate tracks if you plan to change the mix later.
- **Censor Tone** masks or replaces a passage. Under **Censor source**, choose **Tone**, **Buzz**, **Siren**, **Static**, **Gibberish** (scrambled source), **Clipboard**, **Ding** or **Ding dong**. Tone, Buzz and Siren use **Tone frequency (Hz)** from 40 to 8,000 and below half the sample rate. Clipboard repeats the copied sound as needed. **Censor level (dB)** and **Original level (dB)** set the blend. **Transition (ms)** blends at the edges. To hide a word, mark the full word and set the original level to −160 dB. Preview both edges, since the blend can keep some of the word.
- **Mechanize** changes the sample gain with a wave. Under **Modulating waveform → Sine**, **Triangle**, **Square** or **Clipboard**, pick the source. Set **Modulation frequency (Hz)** for a built-in wave. Clipboard repeats the sound you copied. Use **Modulation mix (%)** from 0 to 100 to blend it with the source.
- **Flanger** adds a short delay that moves. **Fixed delay (ms)** sets the base and **Sweep depth (ms)** sets how far the delay moves. **Sweep rate (Hz)** sets the pace. Under **Delay modulator**, choose sine or triangle. **Feedback (%)** sends delayed sound back through the effect. A negative value flips its polarity. **Flanger level (%)** sets the delayed level. Turn on **Set source level independently** to set **Source level (%)**. **Opposite stereo modulation** offsets the sweep on the other side. **Tremolo depth (%)** moves the level up and down. It shows **Tremolo frequency (Hz)** and **Tremolo waveform** (sine or triangle).
- **Frequency Blend** mixes a change in the spectrum with the source. Set the input band with **From (Hz)** and **To (Hz)**. **Pitch shift (%)** can move the result outside that band. **Frequency sustain (%)** sets how much earlier sound stays at its measured pitch. **Feedback (dB)** sends some of the shifted sound through the shift again, even when it falls outside the input band. **Wet gain (dB)** sets the level of the changed signal. **Dry gain (dB)** sets the level of the whole source. **FFT window (samples)** and **Window overlap** set detail and update rate. They start at 1,024 samples and 50%. Try a small pitch shift and low wet gain, then listen to how the notes end as you raise sustain.

## Chain built-in effects and plug-ins

### Render a built-in effect chain

1. Mark the sound. In a project, select the tracks too. Choose **Effects → Effect Chain Editor…**. Check **Apply to**. If a step needs a noise profile or a voice over the mix, copy the reference or voice first.

   ![Effect Chain before adding a step. Add Effect and the chain preset controls are at the top.](images/effect-chain.png)

2. Click **Add Effect** and pick an effect. Repeat to add more. They run from top to bottom. For example, put a high-pass filter before a compressor to stop low rumble from driving it. The list shows effects that fit the channels and keep the rate.
3. Select a step to set its values, modes and curves. Use **Bypass** to skip it and keep its settings. **Move Up** and **Move Down** change the order. **Remove** deletes the step. Keep at least one valid step on for a processed preview or Apply.
4. Use **Preview**, **Stop Preview**, **Switch A/B** and **Match preview loudness** as for a single effect. You can also preview with the other channels or project mix. To save the order, settings and bypasses, enter **Chain name** and choose **Save Preset**. Load it later from **Presets**.
5. Choose **Apply Chain** to render the active steps in one undoable edit. Choose **Cancel** to close the sheet.

### Choose the scope of a plug-in chain

- **Repair a passage.** Mark it and choose **Effects → Apply Plug-ins to Selection…**. In a waveform, **Effects → Plug-in Chain…** opens the same sheet. Check **Apply to**. In a project, the edit acts on the chosen tracks and channels before the mix and track effects. Use **Preview**, **Switch A/B**, **Match preview loudness** or the context switch to check the sound. Choose **Apply** to commit. Undo restores the samples.
- **Keep an effect adjustable.** Select one unlocked project track and choose **Effects → Track Effects…**. Check the title for the track name. In a project, **Plug-in Chain…** also opens the selected track’s chain. For the whole mix, use **Effects → Master Plug-in Chain…**. Save the project to keep the inserts. Mix export uses the track and master effects.
- **Change an effect while listening to live input.** During an input check or take, open the live editor in the project’s **Recording** menu. It lists the track and master effects you can change. You hear the changes through the monitor. The project keeps them when monitoring stops.

### Build and edit an insert chain

1. Click **Add Effect…** and use **Search audio effects** to find a name or maker. **Built-in Effects** lists Apple High-pass Filter, Low-pass Filter, Parametric EQ, Dynamics Processor, Delay and Reverb. **Installed Plug-ins** lists other Audio Units and VST3 effects AUdit found. Click a name to add it, or **Close** to leave the picker.
2. To scan another VST3 folder, click **Add VST3 Folder…** and choose the folder that holds the effects. Use **Folders → Remove** to stop scanning it. Settings also has a folder list and a rescan control. The list of effects and their controls depend on what is installed on your Mac.
3. Select the insert. **Open Plug-in Editor** uses your editor choice. **Parameters…** shows labelled controls. Drag a slider or type a value if there is a field. A vendor editor has the controls the plug-in provides. In a vendor editor, choose **Effects → Read Plug-in Display** to read the text AUdit recognises on screen. You can select and copy it. To check an exact number, use the published parameter.
4. Turn on the box by an insert to use it. Clear the box to skip it and keep its settings. Move or remove a row with **Move Up**, **Move Down** and **Remove**. Each stereo insert can use **Process channels → Both Channels**, **Left Only** or **Right Only**. Choose **Apply** to keep the chain.
5. To set a VST3 shortcut, open its **Parameters** or **Live Parameters** window. Back in AUdit, open **Keyboard Shortcuts**. Find the control or plug-in. Assign **Increase**, **Decrease** or **Focus** to a published writable parameter. Each key press moves a continuous value by 1% of its range, or a stepped value by one step. **Close Editor** uses the document Close key until you give it its own key. The vendor’s accessible controls can also show up in Keyboard Shortcuts. For a vendor control without an accessible action, look for its match in **Parameters…**.

If a plug-in is missing, expand **Unavailable plug-ins** above the tracks. It names the track or master insert. Playback skips it and keeps its settings. Restore it, then choose the project’s **Mix → Recheck Project Plug-ins**. To export without the plug-in, bypass the insert. Export needs the active effects on audible tracks and the master. Input monitoring needs its active effects too.

Play the full project or export the whole mix to hear track and master tails. A preview or waveform plug-in repair ends at the marked edge. AUdit uses a reported tail when it has one. It can measure an Audio Unit past that length. When no length is reported, AUdit measures until it finds one second below −120 dBFS, then trims that silence. AUdit caps extra, unknown or infinite tails at 30 seconds per insert.

## Process a folder of recordings

Save any edits you want to include, then open **Tools → Batch Processing**. It reads the saved files from disk.

1. Choose **Add Files…** or **Add Folder…**. To scan folders within a folder, turn on **Include subfolders** before you choose it. AUdit sorts the paths and adds each one once. It skips hidden items, symbolic links and packages. To take a file out of the list, select it and choose **Remove**.

   ![Batch Processing with two demo sounds in Input files and Add Step below the list.](images/batch-processing.png)

2. Choose **Output encoding**. Open **Encoder Settings…** to set the rate, channel layout and codec options for this batch. Leave **Processing steps** blank to change just the format. For example, add a folder of lossless files and choose MP3 to make listening copies.
3. For a built-in effect, choose **Add Step → Effect…**. Pick the effect in **Operation** and set its values. Choose **Apply** to add it or **Cancel** to close the step editor. For an effect that uses clipboard audio, copy the reference before you open Batch Processing. This applies to clipboard noise reduction, modulation, censorship and voice effects.
4. To cut, keep or mute a stretch of audio, choose **Add Step → Edit…**. **Keep Time Range**, **Delete Time Range** and **Silence Time Range** use **Start (seconds)** and **Duration (seconds)**. Keep saves just that part. Delete closes the gap. Silence keeps the same timing. **Prepend Silence** and **Append Silence** use just the duration. You can enter 0 to 604,800 seconds. AUdit rounds to frames and stops at the end of the file.
5. To test a file or limit a step, choose **Add Step → Condition…**. **Skip File If Shorter Than** and **Skip File If Longer Than** use **Duration (seconds)**. **Apply Next Step Only to Mono**, **Apply Next Step Only to Stereo** and **Apply Next Step Above Sample Rate** control the next effect or edit. Set **Sample rate (Hz)** for the rate check. Put an effect or edit right after the condition. Each check uses the sound as it is at that point in the list. Put a length check before a trim to test the original length.
6. Select a step and choose **Edit…**, **Remove**, **Move Up** or **Move Down**. For example, put the stereo check first, then Channel Mixer, then Peak Normalise. That runs Channel Mixer on stereo files and normalises all the files.
7. To keep the steps for another batch, choose **Save Recipe…**. The JSON file keeps the step order, values, output format and encoder options. **Load Recipe…** fills in those choices and leaves the input list as it is. If an older recipe names only the format, the window uses your current encoder defaults.
8. Choose **Process to Folder…** and pick the output folder. AUdit checks each file it writes and adds a number to the name if needed. Activate a completed filename in the results to show it in Finder. If a file fails, the report names it. AUdit can still finish the rest of the batch. **Cancel** stops the work left to do and keeps completed files.

### Run a saved recipe from Terminal

Run the executable inside AUdit.app. Replace each path with the path on your Mac. Give at least one input file or folder. Create the output folder before you run the command.

```sh
"/path/to/AUdit.app/Contents/MacOS/AUdit" --batch --recipe "/path/to/Recipe.json" --output "/path/to/Outputs" --recursive "/path/to/Recordings"
```

Use **--recursive** to scan subfolders. For an effect that needs clipboard audio, give **--clipboard** followed by the reference file. To pass a filename that starts with a dash, put **--** before it to end the options. Run **--batch --help** to see the syntax.

The command prints the paths it writes. Status 0 includes files you chose to skip. A status of 1 means one or more inputs failed. A status of 2 means an argument or job error. With an older recipe that leaves out encoder options, the command uses the original encoder defaults.

## Split a batch of recordings

Choose **Tools → Batch Split Audio…** to split each recording into its own set of files. You can use it with no document open. It reads saved audio and markers, so save any changes you want to include before you start.

### Set up the batch

1. Choose **Add Folder…** and pick a folder, or choose **Add Files…** and pick the recordings. To include folders within a folder, turn on **Include subfolders** before you choose it. AUdit skips hidden items, symbolic links and packages. To drop a file, select its row in **Input files** and choose **Remove**.

   ![Split Batch with two demo sounds, four pieces per file, and Snap cuts to silence turned on.](images/batch-split.png)

2. Choose a method under **Split by**.

   - **Number of pieces** aims for equal lengths within each file. Set **Pieces per file** to a whole number of 2 or more. It starts at 30. With silence snapping off, the lengths differ by at most one sample frame.
   - **Fixed duration** uses **Seconds per piece**. It starts at 60. AUdit rounds the time to the nearest frame. With silence snapping off, any audio left over forms a shorter last piece. A file needs enough audio for at least two pieces.
   - **Existing markers** uses the saved markers inside the file. The frame at each cut starts the next piece. If a file has no marker inside it, AUdit leaves it in place and lists it in the report.

3. In **Number of pieces** or **Fixed duration**, turn on **Snap cuts to silence** to move cuts into quiet gaps. **Maximum shift (seconds)** starts at 2 and sets how far a cut can move in either direction. AUdit looks for a gap of 50 milliseconds or more at or below −40 dBFS on every channel. It needs quiet audio on both sides of the cut. AUdit keeps the cut order and the number of pieces. It uses the planned cut if no gap fits.
4. Choose **Output Names…**. Enter the text after the recording name in **Folder suffix**. Enter the text before each piece number in **Piece prefix**. Each field takes 1 to 100 UTF-8 bytes. Leave out slashes, colons and control characters. Start the piece prefix with a character other than a period. Check the example and choose **Apply Names**, or choose **Cancel** to discard your changes.

With the defaults **Parts** and **Part**, `Interview.wav` gives you an `Interview Parts` folder with `Part 001.wav`, `Part 002.wav` and so on. AUdit adds a number if that folder name is taken.

### Review and listen to cuts

1. Choose **Preview Batch**. Check **Estimated output** for the batch size. In **Preview files**, check the piece count, size estimate and whether AUdit can move each original to the Trash. This list also shows issues such as a short file or a file with no markers inside it. The final size can differ from the estimate, in particular for compressed files. Choose **Cancel** to stop AUdit while it checks the files.

   ![Batch Preview showing two files and three cut points for the selected file. Cut 1, Listen to Cut and Move Cut are highlighted.](images/batch-split-preview.png)

2. Select a file, then a row in **Proposed cuts**. In **Existing markers** mode, marker names appear beside the times. Choose **Listen to Cut** to hear up to two seconds on each side of the cut in the original. Use **Stop Listening** to end playback. Picking a new file or cut also stops it.
3. To move a cut, select its row and choose **Move Cut…**. Check the cut number and range in the sheet. Under **Units**, choose **Sample frames** for an exact frame or **Seconds** for a time that AUdit rounds to a frame. Enter **Cut position** from the start of the file. Choose **Move Cut**, then use **Listen to Cut** to hear the change. Choose **Cancel** to close the sheet without a change.
4. Choose **Split to Folder…** to use the cuts on screen. The pieces keep their markers on the original samples. **Back to Setup** drops the preview. If a file changed after the preview, AUdit flags it and leaves it in place. Return to setup to preview it again. You can also use **Split to Folder…** from setup to make and save the cuts in one go.

A cut must leave at least one frame in each piece beside it. **Move Cut…** is dimmed if both pieces are one frame long.

### Save the pieces

Turn on **Move originals to the Trash** in setup or **Batch Preview** if you want AUdit to discard the originals. Choose a folder and confirm **Split and Move Originals**. Choose **Cancel** to return to the tool. The box starts off and clears at the end of a batch. AUdit moves an original at the end, once it saves and checks all that file’s pieces. Failed files, files open in AUdit and files the preview marks as ineligible stay in place.

**Cancel** stops the work left to do. AUdit keeps complete sets of pieces it has saved. If you cancel during the move to Trash, files already moved stay in the Trash.

Check the piece counts and errors in **Results**. Select a recording with saved pieces and choose **Show Parts in Finder**. Choose **Back to Setup** to return to the input list. AUdit takes any files it moved to the Trash out of that list.

To run a batch again after an error, choose **Retry Failed Files**. This uses the same split and name settings for files with split or export errors. A recording with all its pieces saved counts as complete, even if the move to Trash failed. To include files the batch did not reach, choose **Back to Setup** from **Results**.

If a failed file had a cut you moved, AUdit opens a new preview for the retry. It keeps your moves when the file still matches the first preview. A changed or missing file shows **Manual cut adjustments cleared**. Check its cuts again. Choose **Split to Folder…** to pick a folder. Set **Move originals to the Trash** again if you want to move the originals.

The pieces keep the original rate and channels. PCM WAV and AIFF, FLAC and Apple Lossless keep their formats. AUdit writes other readable formats as WAV. It keeps the tags, artwork and markers the format can store. Marker times start from the start of each piece. A FLAC disc cue sheet can lose its disc layout if a piece has only part of the disc.

### Reuse split settings

Choose **Presets…** to keep the split method, piece count or length, silence snapping and names. Enter a unique **Preset name** and choose **Save Preset**. To use it, choose it in **Saved presets** and select **Load Preset**.

- To rename a preset, select it and choose **Rename Preset…**. Enter a unique **New preset name** and choose **Rename Preset**. **Cancel** closes the form.
- To change the settings in a preset, make the changes in setup. Open **Presets…**, select the preset and choose **Update Preset…**. The command is available when the current settings are valid and differ from the preset. Choose **Update Preset** to save the new settings and output names under the same name. Choose **Keep Preset** to cancel.
- To take out a preset, select it and choose **Delete Preset…**, then **Delete Preset** to confirm. Choose **Keep Preset** to cancel.

Choose **Close** to return to the batch. The current batch supplies the inputs, folder and Trash choice.

With VoiceOver, move by control name and use VO–Space to activate a control. Interact with **Input files**, **Preview files**, **Proposed cuts**, **Results** and **Saved presets** to read their rows. AUdit reads the new cut position and gives a summary at the end of a preview or split.

To set a key, search for **Batch Split** in **AUdit → Keyboard Shortcuts…**. The list has **Batch Split Audio…** and the controls for preview, names, presets, retries and confirmation. The menu command starts with no key.

## Join files, split chapters and read CDs

To join two or more files, open **Tools → File Merger**.

1. Choose **Add Files…**. Select rows and use **Move Up**, **Move Down** or **Remove** to set the order. The first file sets the working sample rate and channel count.
2. For a marker named after each input, turn on **Add a marker at the start of each file**.

   ![File Merger with two demo files in order and Add a marker at the start of each file checked.](images/file-merger.png)

3. Choose **Save Merged File…** and give the output a name separate from the inputs. Choose a format. For join markers, choose WAV, AIFF or FLAC and turn on **Include markers**. To change the rate or layout, open **Encoder Settings…**. AUdit writes one new file.

To make a set of files from one waveform, place markers with **View → Markers**. Put at least one marker between the start and end of the sound.

1. Choose **Tools → Split at Markers**. Check the start and end times in **Section**.

   ![Split at Markers lists four sections with their times before exporting them as separate files.](images/split-markers.png)

2. Choose **Output encoding** and set the options in **Encoder Settings…**. Choose **Export Sections to Folder…**. AUdit writes a numbered file for each span up to, between and after the internal markers. The frame at a boundary starts the next section.

The tool uses the audio and markers as they were when it opened. If you move a chapter marker, open the tool again. The source stays open for more edits.

To read tracks from a CD, insert the disc. Open **Tools → Read Audio CD Tracks** and choose **Refresh**. Select **Audio CD** and choose **Add CD Tracks…** to pick the tracks you want. Choose **Remove** to drop a track. Use the steps, recipes or encoder settings you use in Batch Processing. Choose **Process to Folder…** to make one output file per track. If no CD appears, check that Finder shows the disc and choose **Refresh** again.

## Measure levels and compare files

Open **Tools → Amplitude Statistics** to check the open waveform, with its unsaved edits. Choose **Analyse → Selection** to use the marked span or **Entire File** to use the whole sound. With no marked audio, the tool selects **Entire File**. The tool uses the samples and range from when it opened. Read the section for each channel.

![Amplitude Statistics for the selected passage, with peak, first peak time and RMS rows for each channel.](images/amplitude.png)

- **Peak** shows the largest absolute sample level in dBFS. **First peak at** shows the first time and frame it reaches that value. **RMS level** measures sustained signal energy. Digital silence reads −∞ dBFS.
- **Minimum sample** and **Maximum sample** show the most negative and positive samples. **Mean / DC offset** shows the signed average. If the mean stays away from zero, check it with Remove DC Offset or Offset.
- **Samples at or above full scale** counts samples whose magnitude is 1 or more. **Nonfinite samples** shows up if the file has invalid sample values. The count alone shows how many samples hit full scale. Listen at the peak times to check for clipping.

To compare saved audio, open **Tools → Compare Files**. Choose **First file** and **Second file**, then choose **Compare**. Check **Sample rates**, **Channels** and **Lengths (frames)** first. If the rates and channel counts match, read **Different samples in common range**, **First difference**, its **Channel** and **Maximum absolute difference**. Check each length for extra sound at the end.

Use this after a lossless re-encode at the same rate, channel count and sample precision. The tool compares decoded samples, so names and text tags can differ. It checks samples when both files have the same rate and number of channels.

## Set playback speed and measure wow and flutter

Play a steady test tone from a record or tape into a line input on your interface. For phono-level outputs, put a phono preamp between the turntable and interface. Choose **Tools → Speed and Wow & Flutter…**. You can measure a hardware input with no document open. Allow microphone access if macOS asks.

### Choose an input and adjust speed

1. Under **Source**, choose **Input Device**. Choose the **Device** and **Input channel** that carry the tone. Choose **Refresh Inputs** after you connect an interface.
2. To use a project’s input route, open the tool from that project. Choose **Source → Project Track**, then choose a **Track**. Set its input in **Track Settings… → Recording → Source**. AUdit can use hardware, system audio and app audio. Allow system audio recording if macOS asks. You can use a disarmed track. The tool reads the input before track gain and effects. For a route with more than one channel, choose **Input channel**. Choose **Refresh Inputs** if you change the track’s route.
3. Set **Reference tone** to the frequency on the test record or tape. Choose **1 kHz**, **3 kHz**, **3.15 kHz** (the default), **6 kHz**, **10 kHz** or **Custom**. For **Custom**, type a **Custom frequency (Hz)** of 200 to 50,000 Hz. It must be at or below 45% of the input sample rate.
4. To see an RPM estimate, enter a **Nominal speed (RPM)** above 0 and up to 100,000. For 33⅓ RPM, enter 33.333333. AUdit scales that speed by the measured frequency divided by the test frequency. Leave the field blank to hide the RPM estimate.
5. Play the tone and choose **Start Live Reading**. Read **Live frequency** in hertz. VoiceOver reads the value by name. Check **Speed error** and the **Speed** estimate if you entered an RPM. A positive error means the machine runs fast. Adjust the machine until the frequency is close to the reference and the error is close to zero. Choose **Stop** to free the input. Read the last value in **Last live frequency**.

### Capture variation over time

1. Set **Measurement method** and **Weighting**. They start at **RMS** and **Standard 4 Hz weighting**. When you pick a named method, AUdit sets its suggested tone and weighting. Change either to match your test media or check a different band.
2. Set **Capture duration (seconds)** to 1 to 120. It starts at 30. High input rates can limit the length. **NAB average-responding RMS** needs at least 10 seconds. **AES6 / IEC 2-sigma** needs 5 or more. **JIS square-law RMS** needs 2 or more. A longer, clean stretch helps you see slow changes and compare points on the tape or record.
3. Stop the live reading. With the tone playing, choose **Capture Sample**. Use **Cancel Capture** to end it early. When the run ends, read **Last sample mean frequency** and **Speed error**. Speed error compares the mean frequency with the reference. Wow and flutter measure how much speed varies around that mean.

   ![A completed 30-second measurement from Demo Interface. The mean frequency, speed error and estimated RPM appear above the Last Sample results.](images/speed-wow-flutter.png)

4. Read **Last Sample** for the chosen method’s result. It also shows **Unweighted RMS**, **Weighted RMS (WRMS)** or **Filtered RMS**, **Wow RMS**, **Flutter RMS**, **Filtered peak**, **Filtered peak-to-peak**, **Tone level** and **Mean frequency**. If AUdit loses the tone, check the input, pitch and level and try again. If you see full-scale samples, turn down the input gain and take a new sample.
5. Open **Report format**, next to **Export Report…**. It starts at **HTML**. Choose **HTML** or **CSV**, then **Export Report…**. Pick a folder and choose **Export**. Open the HTML in a browser or import the CSV into a spreadsheet. Both give the settings, summary and measurements over time. The capture runs apart from the document’s tracks and edits.

### Compare weighting and measurement methods

Weighting sets how much each speed change counts based on how often it repeats. A 4 Hz change repeats four times per second. The test tone itself plays near its own frequency.

- **Standard 4 Hz weighting** gives changes near 4 Hz the most weight. Choose **RMS** with this weighting for weighted root mean square (WRMS). **Unweighted** measures about 0.5–200 Hz. To check each band on its own, use **Wow only** (0.2–6 Hz) or **Flutter only** (6–200 Hz). The tone or input rate can lower the top of the band. Read **Modulation bandwidth upper limit (Hz)** in the report. [CCIR Recommendation 409-1, weighting table](https://search.itu.int/history/HistoryDigitalCollectionDocLibrary/4.277.43.en.1006.pdf)
- **RMS** measures sustained variation through the capture. **Peak** gives the largest absolute change around the mean. **Peak-to-peak** measures from the lowest to the highest.
- **IEC / DIN / CCIR quasi-peak** uses a 3.15 kHz tone. It estimates how the meter rises and falls. BS 4847 and IEEE 193 / ANSI S4.3 belong to this group. **AES6 / IEC 2-sigma** also uses 3.15 kHz. It estimates the level that about 5 percent of timed peaks exceed. [IEC 60386](https://webstore.iec.ch/en/publication/2015), [IEC 60386 Amendment 1](https://webstore.iec.ch/en/publication/2014), [AES6](https://www.aes.org/publications/standards/preview.cfm?ID=15), [BS 4847](https://knowledge.bsigroup.com/products/method-of-measurement-of-speed-fluctuations-in-sound-recording-and-reproducing-equipment)
- **NAB average-responding RMS** uses a 3 kHz tone. It averages rectified changes and applies the response of a volume-unit meter to estimate peaks that recur. It reports RMS for a sine wave change. **JIS square-law RMS** also uses 3 kHz. It squares the changes before it averages them and measures over a longer time. [NAB reel-to-reel standard](https://www.worldradiohistory.com/Archive-NAB-Publications/NAB-Standards-Magnetic-Tape-Recording-1965.pdf), [Audio Precision System Two manual](https://www.audioprecision.com/fileadmin-ap/technical-library/APWINforSystemTwoUserManual20.pdf)

The named methods estimate what those meters would read. To compare two runs, use the same test media, tone, input, method, weighting and length. To set keys, search **AUdit → Keyboard Shortcuts…** for **Speed and Wow & Flutter**. You can assign the menu command or the window controls. **Stop or Cancel** follows the task that is running.

## Expression Evaluator

Open **Tools → Expression Evaluator** to generate audio or change a selection with a formula. AUdit runs the formula for each sample. To make a new sound, choose **Destination → New Sound**. Set **Duration (seconds)** up to 24 hours, **Sample rate (Hz)** from 1 to 384,000 and **Channels** from 1 to 32. To change a passage, mark it in an open waveform, choose that waveform as the destination and check its edit channels.

1. Enter a **Formula** or choose **Load Preset → Sine Tone**, **White Noise** or **Half Volume**. **x** (Constant x), **y** (Constant y) and **Frequency f** start at 0, 0.25 and 440. To make a one-second 440 Hz sine at quarter amplitude, choose New Sound and set its length, rate and channel count. Use `y*sin(2*pi*f*t)`.

   ![Expression Evaluator set to New Sound with the sine formula and its amplitude and frequency constants.](images/expression.png)

2. To read a span in another open document, mark that source audio. Use **Insert Source** to add a numbered expression such as `wave2(n)`. It reads from the start of that document’s marked range. If you need more channels than the source has, AUdit uses its last channel for each extra channel.
3. Choose **Preview** to hear up to the first five seconds. Choose **Stop Preview** to stop. **Create Sound** opens the new sound. **Apply to Selection** replaces the marked sound in the destination. You can undo that edit. If AUdit finds a formula error or a nonfinite sample, read the error and fix the formula.
4. To keep the formula, enter a **Preset name** and choose **Save Preset**. Use **Delete Preset** to remove a formula with that name. You can change x, y and f when you use the formula again.

### Formula reference

- **n** is the frame in the marked destination, starting at 0. **N** is the length in frames. **t** is the time in the document, in seconds. **T** is the time per frame, and **sr** is the sample rate. **ch** is the channel, starting at 1. **pi** is π. Use the case shown. For example, `n` and `N` have different meanings.
- **wave(index)** reads the destination at the nearest frame. At a frame the formula has already processed, it reads the result of the formula. **wave2(index)** and other numbered sources read the marked audio in their source. An index outside the range returns zero. To feed earlier samples back in and create echoes 0.1 seconds apart, try `wave(n)+0.25*wave(n-0.1*sr)` on a passage with room for the echoes to fade.
- Use **+**, **−** (type a hyphen), **\***, **/**, **%** and **^** to add, subtract, multiply, divide, take a remainder or raise to a power. **<** and **>** compare values and give zero or one. Use parentheses to group terms. Use radians with **sin**, **cos**, **tan**, **asin**, **acos**, **atan**, **sinh**, **cosh** and **tanh**.
- **abs** gives the absolute value. **sqrt** gives the square root. **exp** gives the natural exponential. **log** gives log base ten and **ln** gives the natural log. **sgn** gives the sign. **int** rounds towards zero.
- **step(v)** gives 0 for a negative v and 1 in other cases. **limit(v)** keeps v between −1 and +1. **rand(v)** picks a random number from 0 up to but excluding 1 and multiplies it by v. **db(v)** changes an amplitude magnitude to decibels. **idb(v)** changes dB back to a multiplier. For example, `wave(n)*idb(-3)` turns the samples down by 3 dB.

## Type a voice track or transcribe a waveform

Choose **Tools → Speech Converter → Text to Speech** to make an editable sound from text.

1. Choose a **Voice** from the voices installed in macOS, or leave **System Default**. Set **Speaking rate** and type in **Text to speak**.
2. Choose **Create Sound**. Play the new sound. Check the words and timing. Edit or save it, or copy it for Voice Over. To insert speech at the playhead or use a pronunciation list, see [Generate text to speech](#generate-text-to-speech).

   ![Speech Converter with Text to Speech and Audio to Text conversion choices, voice and speaking rate controls, and a text area.](images/speech-tool.png)

Open a waveform that has sound. Choose **Tools → Transcribe Audio**. You can also open Speech Converter from a sound and change Conversion to **Audio to Text**.

1. Choose **Audio → Selection** or **Entire File**. Pick a **Language** and choose **Transcribe**. The tool captures the sound when you open it, including unsaved edits. It uses speech recognition on the Mac. macOS can ask to download the language. An older on-device recogniser may need Speech Recognition permission and a temporary mono file in the scratch folder.
2. Check and edit the **Transcript**. Use **Copy Transcript** to put it on the system clipboard or **Save Text…** to write a UTF-8 file. For timed subtitles or to search a transcript and find a spot in the audio, choose **Analysis → Timed Captions…**.

## Find, hear and edit passages with Audio Analysis

1. Open a sound or project. Choose **Analysis → Show Analysis Pane** or click the analysis button at the right of the default toolbar. The pane opens beside the waveform or timeline. In a narrow or short window, it moves below the editor. This strip has buttons to move through findings and hear them, plus a **Finding actions** menu. To use the strip at any size, turn on **Always place analysis below the editor** in **Settings → Analysis**.
2. Check **Analysis source**. On first use, AUdit uses a single selected track. With several tracks selected, it uses the mix. It uses a single selected channel on its own. It starts with all channels for other waveform channel sets. If you mark a short part of the sound, AUdit starts with **Marked range** on. You can change the track, channel and range without changing the edit target.
3. Choose **Run Analysis** and pick a task. You can also choose **Analysis → Run Analysis** or assign a key to the task in Keyboard Shortcuts. A menu command can open the pane and start the run at once. **Cancel** stops the run and keeps past results.

   ![Audio Analysis pane next to the stereo waveform, with a loudest passage result and the corresponding finding on the waveform.](images/analysis-pane.png)

4. Select a finding to read its time and what AUdit found. A violet bracket marks the span on the waveform, overview or track lanes. When you zoom out, a short chevron marks a span too small to draw. The playhead, edit channels and brackets stay in place as you browse. Choose **Audition** to hear the span. Choose **Select Range** to set the brackets. In the strip, find **Select Range** under **Finding actions**.

If you filter out all rows, choose **Clear Filters**. After a run, open **Finding actions → Analysis Status…**. Read the full result or error. This can name a speech or sound service that did not start. Set **Settings → Analysis → Show finding ranges on waveforms and tracks** to show or hide the bracket. **Announce completed analyses** controls whether VoiceOver reads the result while the pane or window for that document is active.

Choose **Analysis → Open Analysis Window…** for the full list, captions, playback history, graphs and requests. The pane and window share the source, filter and selected finding. **Focus Analysis Pane** opens or focuses the pane. In the wide pane, it puts focus on the list if you have selected a row. Choose **Analysis → Return to Audio Editor** to go back to the waveform or lane. Hiding the pane also returns focus. Close the last view to stop the run and playback. Open it again to see the results you had.

Open the context menu on the waveform or track lane. From there you can show or hide the pane and open captions. You can also describe the marked sound or find sounds like it. In a lane, the command uses the track you clicked. An example needs at least half a second of marked sound and room for a match on one side. For a waveform with several channels, use one channel or all of them for context analysis. You can choose one channel in the pane’s source menu.

### Speech, sounds, searches and captions

- To find words, choose **Transcribe Speech** and **Run**. Enter a word or phrase in **Find words or filter findings**. **Show → Word** reads the word times from the transcript. Use **Find Repeated Takes** to look for the same words in more than one spot. Listen to each take before you choose one. If you fix the text of a caption, it keeps its span. Searches use that span until new word times are available.
- To keep speakers apart in an interview, select their microphone tracks and run **Transcribe Selected Tracks**. Give the tracks names you can tell apart. AUdit labels the results and captions with the track names. **Show → Speaker or track turn** shows each microphone’s spans, including where they overlap. Captions can overlap too. If voices share a mic, the recogniser cannot tell which speaker is which.
- To mark speech and gaps with quiet background sound, run **Speech and Room Tone**. **Recognise Sounds** uses Apple’s sound classes for events such as laughter or typing. Type an event name to filter the list. A finding can include other sounds near the event. Listen with time on each side before you place either bracket.
- To find repeats of an example, mark at least half a second and run **Find Similar Sounds**. AUdit searches the rest of the source. Run **Match a Reference Recording** to pick a file. AUdit checks local Shazam signatures to find parts that use that sound.
- To search by topic, pick **Find a Topic** and fill in **Topic to find**. AUdit puts the best transcript matches first. The findings filter keeps its text and selection as you type. For matches with related words, the language needs a sentence embedding. Literal matches can work without one.
- To get chapter names, run **Suggest Chapters**. Apple Intelligence works on the Mac and proposes names from numbered parts of the transcript. Each name comes with the text it came from. Select a chapter and use **Name Finding…** to change its name. Add markers one at a time or confirm **Add All Shown…**. AUdit keeps markers that are already at the same frame.
- Choose **Analysis → Timed Captions…** to go straight to the caption editor. If the list is blank, choose **Transcribe Speech** or **Recognise Sounds**. In a project you can also run **Transcribe Selected Tracks** for the mics you selected. Once you have a caption, use **Generate Captions** for those tasks. Select a row to hear it or change its words. You can set the start and end frames or pick other words if AUdit shows them. **Follow playback** shows the caption at the editor or audition position. **Translate Captions** drafts text for supported Apple Translation languages. Edit either text and export original, translated or bilingual **SubRip (.srt)** or **WebVTT (.vtt)**. AUdit puts sound names in brackets. Choose the speech and translation languages in **Settings → Analysis**.

### Navigating and editing findings

Select a row and choose **Audition** to hear it with context. Use the menu to loop the span or turn on **Focus on Dialogue** for mono or stereo. That keeps the speech band and turns down the stereo side signal. To change the edit, choose **Move Playhead**, **Set Start**, **Set Finish** or **Select Range**. If a new start falls past the old finish, the selection goes to the end of the document. If a new finish falls before the old start, it starts at frame zero.

In **Edit Range**, choose **Cut Finding Audio**, **Silence Finding Audio** or **Censor Finding Audio…**. These target the finding. In a project, choose an editable track or a finding with a track label. Use the document’s Undo to reverse an audio edit.

In the list, VoiceOver rotors group speech and words, speakers and tracks, sound events, music sections and recording faults. Rows give the time, channel, source and confidence where known. Open **Analysis → Findings** to see which commands you can bind to keys. **Add Marker Here** marks the playhead. **Add Marker at Finding** marks the selected finding.

To use a finding in the macOS Shortcuts app, add AUdit’s **Use Audio Finding** action. For **Action**, choose **Next finding**, **Previous finding**, **Audition finding**, **Select finding range**, **Add marker at finding** or **Stop audition**. **Audition Next Finding** moves and plays in one step. **Add Marker Here** uses the playhead and starts with **Name → Marker**. Change the name if you want. Open the AUdit document you want to use. Have an analysis result ready for actions that use a finding.

### Review findings in the editor

Choose **Analysis → Findings → Show Findings Lanes**. The filtered results appear below the waveform or the tracks they affect. Mix findings appear under tracks you can hear. The top stroke means **To Review**, the middle means **Keep**, and the bottom means **Repaired**. Click a stroke to select and highlight the finding. Use **Previous Finding** or **Next Finding** to move by key. This leaves the playhead, brackets and edit target in place.

1. Open **Analysis → Findings → Review Status**. You can also use the finding’s context menu or **Finding actions → Review Status** in the pane.
2. Choose **Mark Finding for Review**, **Keep Finding** or **Mark Finding Repaired**. New findings start as **To Review**.
3. In the Analysis window, set **Review State** to **To Review**, **Keep**, **Repaired** or **All States**. If your change hides that row, AUdit moves to the next one if it can.

Choose **Analysis File → Save Analysis…** before you close. The file keeps the results, caption edits, translations and graphs. The saved file has readable transcript text. Choose the same track and channel, then use **Open Analysis…**. AUdit checks the samples, rate, length and channel count. Keep the original audio to reopen an analysis after a lossy export changes the samples. **Undo Analysis Change** and **Redo Analysis Change** work on the current source.

AUdit keeps findings and their review states when it can match the audio after an edit. A repair can drop a finding if it changes the sound. A clip gain edit clears old findings from that clip. Run analysis again if samples, effects or timing have changed. The analysis file keeps review states. The audio or project file keeps document markers. In a reopened project, use **View → Markers** to select the next or previous marker span or move a bracket. Spoken positions can include project and track marker names.

### Stage edits from findings

Open **Analysis → Findings → Staged Edits** or the finding’s **Edit Range → Staged Edits** menu. Choose **Stage Cut**, **Stage Room Tone Replacement** or **Stage Clipping Repair**. A staged cut closes the gap on its source. In a project, the finding must use one editable track and all its channels. A staged clipping repair needs the same source as **Repair Clipping…**.

To replace a sound with room tone, play a room-tone finding. Choose **Use Finding as Room Tone**. Select the finding you want to replace on the same track and channels. Choose **Stage Room Tone Replacement**. AUdit repeats the room tone if needed and keeps the span the same length. In a project, each span must fit a compatible clip. The chosen audio must be clear of overlaps and fades, and the clips must have no gain change.

1. Open **Review Staged Edits…** from the menu or the Analysis window. Select a row to check its target, range and timing change.
2. Set **Include Selected Edit** to keep the row in the batch or leave it out. To drop it from the list, choose **Remove Selected Edit**. If two included edits overlap on the same target, leave one out or remove it. If the audio changed, remove old rows and stage edits from the current sound.
3. In **Audition Scope**, choose **Selected Edit** or **All Included Edits**. Use **Play Original** and **Play Proposed** to hear the change. In a project, you hear the mix. Use **Stop** to end the audition.
4. Choose **Apply Included Edits** when ready. You can undo the whole group in one step. **Applied from This Review** lists the edits you have made in this session.

### Findings and music commands in the menu bar

Mark an example and choose **Analysis → Find Sounds Like Selection** to find another copy of that sound. In **Analysis → Findings**, use **Move Playhead to Finding** to go to the start of a result. **Set Start at Finding** and **Set Finish at Finding** move one bracket. **Select Finding Range** moves both. **Add Marker at Finding** marks the result. **Add Marker Here** uses the playhead.

On macOS 27 or later, run **Musical Structure**. Choose **Analysis → Music → Next Downbeat**, **Next Musical Section** or **Next Vocal Entry** to jump ahead. Use **Select Four Bars** to set a measured range. **Loop This Musical Phrase** plays the phrase at the playhead in a loop. **Add Markers at Section Boundaries…** makes editable markers once you review the names.

### Music, quality and playback review

On macOS 27 or later, run **Musical Structure**. Use the whole sound or mark a span first. The results can include beats and bars, tempo, keys, sections, phrases, segments, vocal and instrument activity, pace and loudness. Apple gives each range a number. Select a section and use **Name Finding…** to rename it. **Add Markers at Section Boundaries…** lets you review the names before it adds the markers.

You can jump to a last downbeat with no confirmed end. In **Analysis → Music**, **Select Four Bars** needs four full bars in a row. To loop those four bars, set an editor play button to play the selection on repeat. The music results depend on the sound.

Run **Recording Quality** to look for possible clipping, digital dropouts, channel imbalance that lasts, quiet parts and level changes. The report uses sample frames. If AUdit has speech activity or a transcript, it can label a dropout that occurs during speech.

- Choose **Describe Selection…** or **Compare Channels…** to open the measurements. Switch the envelope between RMS and sample peak. VoiceOver can read or play the chart.
- Use **Next Significant Level Change** to move to the next measured change. **Find Loudest Passage** looks for the strongest RMS window in the chosen channel or mix and moves the playhead there. AUdit estimates fade starts and ends from RMS readings taken every 100 ms. A frequency reading gives its time window and channel.
- In Equalizer or Parametric EQ, choose **Compare EQ Bands in Audio**. Pick a channel and a window position in the selection. **Measured change in band energy** compares the same frames in the input and processed audio, across up to seven bands. A band that is too quiet to measure reads **Below measurement floor**.

To measure loudness, choose **Analysis → Run Analysis → Loudness and True Peak**. Set the waveform, channel or project source first. Use **Marked range** to measure just the selection. In the full window, go to **Measurements → Loudness and True Peak**. Choose **Measure Loudness and True Peak** after a change to the source or range.

Read **Measured range** for the start and end. The report gives integrated loudness in LUFS, loudness range in LU and **True peak by channel** in dBTP. True peak estimates the peaks between samples. **Short-term loudness** measures full three-second windows, spaced one second apart, for supported layouts from mono to 7.1. Set **Sort by** to **Time** or **Loudest First**. Select a row and choose **Move Playhead** to go there. VoiceOver reads the time and level. Use **Export CSV…** to save the report.

To fix possible clipping, run **Recording Quality** and select the finding. Choose **Repair Clipping…** from its actions or **Analysis → Findings**. The tool needs a flat clipped run of up to 10 milliseconds on one channel, with intact samples on each side. In a project it needs one unlocked clip with no processing on that audio.

1. Check **Target** and **Range**. Switch between **Play Original** and **Preview Repair** to hear the change. AUdit lowers both previews by the same gain if the peaks need headroom.
2. Choose **Stop** to end the preview. Choose **Apply Repair** to replace the clipped samples or **Cancel** to close the review. **Edit → Undo** brings back the original samples.
3. Check headroom before you save or export to an integer or lossy format.

Run **Prepare Playback Review** to collect speech, likely sounds and quality findings. Open **Playback** and play the sound. The caption area follows the playhead or audition. The history keeps past events in time order. Choose **Show Current Event**, or pick an earlier event and choose **Audition Event**. If the speech language is unavailable, you can still review sounds and levels.

In **Commands**, you can type “find the loudest passage on the left channel.” Read what AUdit plans to do. Choose **Perform Proposed Command** to run it. The editor works out the levels and sample positions.

To work with a compatible spatial recording, choose **Analysis → Spatial Audio Mix…** and pick the original with Apple Audio Mix metadata. AUdit checks whether the Mac supports Cinematic. Choose Cinematic, Studio or In Frame and set the strength. Listen to or export Original, Adjusted Mix, Removed Audio, Foreground Speech or Background Ambience. Choose **Open Original and Stems as Tracks** to make an editable project with the sources lined up. For standard stereo recordings, use Focus on Dialogue and the other repair tools.

### Recording history, settings and plug-in displays

To keep a log as you record, turn on **Live captions and history while recording** in **Settings → Analysis**. It stores word times, sound labels, levels, markers and warnings in Record Audio, Record in Selection, dictation and armed-track recording. Install a speech language for live text. In a multitrack take, AUdit takes caption audio from the selected armed track, or the first armed track if none is selected. Each armed input provides its own levels. Live text may change before it is final. Saved captions and sounds appear in Analysis.

Go to **Settings → Storage & Recovery → Review Recoverable Takes…**. Select a take and choose **Recording History…**. Filter the events or select one to hear it. The history stays with the take.

Use **Analysis** settings to set how much you hear before and after a finding. They also have Dialogue Focus, search limits, match scores, repeat word counts and the loudest-passage window. You can also set pause and dropout lengths, quiet and overload levels, channel imbalance, level change and the room-tone ceiling. Speech and captions have their own settings for languages, detector sensitivity, minimum sound confidence, live recording history, playback-follow and macOS caption appearance. Search by the control name to change or reset it.

For example-sound matching, set **Sound similarity processing** to let Core ML choose, or use CPU only, CPU and GPU, or CPU and Neural Engine. Apple chooses how its other analysers run. Open **On-device availability** to check the speech language, translation pair, Apple Intelligence and media framework support. AUdit uses Apple’s built-in tools on the Mac. Speech and translation may need language files managed by macOS. Chapters and command requests need Apple Intelligence and a supported language.

Open an Audio Unit or VST3 vendor editor, then choose **Effects → Read Plug-in Display** to read its visible text. AUdit marks the text as inferred. You can select or copy it. Use the published parameters or the vendor’s accessible controls to check or change a value. In Noise Reduction, use the comparison controls to hear the original, the processed sound or the removed noise at the same spot. VoiceOver can also read the effect and EQ graphs.

## Work through the Analysis window

Choose **Analysis → Open Analysis Window…**. In a project, use **Source** to choose **Project mix** or a track. Under **Channels**, choose **All**, **Left**, **Right** or a numbered channel. Turn on **Marked range** to analyse the passage between the brackets. If a command asks you to transcribe the passage first, transcribe it and try the command again. Choose **Return to Editor** to move keyboard focus back to the document.

![Audio Analysis window showing its five tabs and a Loudest Passage result in Findings.](images/analysis.png)

### Findings and commands on an individual result

1. Choose **Findings**. Pick a method in **Analysis**, set **Marked range** if needed, then choose **Run**. From the pane, **Run Analysis → More Analyses…** opens these controls. Use **Cancel** to stop a run. Look beside the status indicator for the result or error.
2. Enter a word or phrase in **Find words or filter findings**. Use **Show** to narrow the results by kind. The count is for the rows shown. **Clear Filters** clears both choices. Choose **Word** to find timed words. For a quote, search for words that stand out and play the result before you place a bracket. **Next Finding** and **Previous Finding** move through the rows shown.
3. Select a row and check its time, kind, title, detail and confidence if shown. Its main action plays the finding. **Audition Finding** plays the selected row. **Audition Next Finding** moves on and plays. Use **Stop Finding Audition** to stop. Use the **Audition** menu for **Loop Finding** and **Focus on Dialogue**. Dialogue focus affects what you hear in supported mono or stereo audio. It leaves the source audio as it is.
4. Open the row’s context menu or use the buttons. Choose **Move Playhead**, **Select Range** or **Add Marker**. Click the arrow by Select Range to open **Edit Range**. Choose **Set Start**, **Set Finish**, **Select Range**, **Cut Finding Audio**, **Silence Finding Audio** or **Censor Finding Audio…**. For example, find a cough with Recognise Sounds and listen to it. Check the mic and choose Silence Finding Audio to keep the timing. For a mix finding, pick an editable track or a finding with a track label before you edit.
5. Open **Add Markers**. Use **Add Selected Marker** for one row. To rename a section, segment, phrase or suggested chapter, choose **Name Finding…**. Enter the **Finding name** and choose **Rename**. **Add All Shown…** uses the rows on screen and asks you to confirm with **Add Markers**. For chapters, filter to chapters and check the names before you confirm. To mark the playhead, choose **Analysis → Findings → Add Marker Here**.

### Correct, translate and export timed captions

1. In **Captions**, choose **Transcribe Speech** or **Recognise Sounds**. In a project, you can also choose **Transcribe Selected Tracks**. Set **Marked range** before you run the task to use just that span. Use **Generate Captions** once captions exist. Speech rows show the words, sound rows name the events and a track caption shows its **Source**.
2. Select a row and click **Audition Caption** to hear it. Edit **Original caption** or choose **Alternative wording** if the recogniser offers another version.

   To change the timing, enter **Start frame** and **End frame**, then click **Set Bounds**. The end must follow the start and fit the recording. A track caption has to fit its track even in **Project mix**. Check the **End frame** help for the highest value. AUdit drops word times outside the new bounds. Use **Follow playback** to see the caption at the editor or audition playhead.
3. Set the source and translation languages in **Settings → Analysis**. Choose **Translate Captions** to draft a translation. Check each **Translation** field, fix the words or type your own. Check each speech row before you export. Sound names stay in brackets.
4. Choose **Export language → Original**, **Translation** or **Original and translation**. Open **Export Captions → SubRip (.srt)…** or **WebVTT (.vtt)…** and choose where to save. Both formats keep the times. A bilingual spoken caption puts the original before the translation.
5. To keep captions you can edit, choose **Analysis File → Save Analysis…**. Use **Undo Analysis Change** and **Redo Analysis Change** in that menu to undo and redo edits to the current analysis.

### Playback, Measurements and Commands

- In **Playback**, find events in the order they happened. If the list is empty, run **Prepare Playback Review**. Play the document and watch or read the caption area as it follows the sound. Use **Show Current Event** for an active event. If there is no active event, **Show Most Recent Event** goes to the last one you reached. To hear an older event, select it and choose **Audition Event**.

![Measurements tab with Loudness and True Peak selected and the resulting loudness report.](images/analysis-measurements.png)

- In **Measurements**, choose **Measure Recording Quality** for the first run or **Measure Again** to run it again. Use **Marked range** to check one span. Set **Graph measurement** to switch the level history between peak and RMS. Check the report below the graph for times and channels. For a sudden level change, run Recording Quality, choose **Analysis → Measurements → Next Significant Level Change**, then listen there. This helps you tell a fault from a change made on purpose.
- In **Commands**, type a request in **Describe an editing task** when on-device interpretation is available. Choose **Interpret Request** and read the proposal. **Perform Proposed Command** runs it and goes back to Findings. Ask to find words, a topic, a sound or a loud part in one channel. You can go to a downbeat or vocal entry, select bars or loop a phrase. You can also ask for chapter names, a description of the marked sound or a channel comparison. Some requests need music or speech analysis first.

### Use spatial stems from a compatible recording

1. Open **Analysis → Spatial Audio Mix…** and choose **Choose Recording…**. Pick the original with a spatial audio track and Apple Audio Mix metadata. You need a Mac that supports the framework.
2. Choose **Mix style → Cinematic**, **Studio** or **In Frame**. In **Output to audition or export**, choose **Original** for the unadjusted sound or **Adjusted Mix** for the new mix. **Removed Audio** is the original minus the adjusted mix. Choose **Foreground Speech** or **Background Ambience** for that stem. For Adjusted Mix and Removed Audio, **Mix strength** ranges from 0% to 100% in 5% steps.
3. Choose **Audition** and **Stop** to compare. **Export Output…** saves the output with the chosen encoding. Give it a path separate from the source. For an editable mix, choose **Open Original and Stems as Tracks**. The new project has three aligned tracks. AUdit mutes Original so it does not double the sound of the speech and ambience together. Set the track levels, listen and save.

## Save and export

Choose **File → Save** or press **Command+S** to save a sound. If you’ve added tracks to a sound file, the usual save writes the mix to that file. AUdit shows the file name and asks what you want to save.

- **Save Mix** writes the mix to the sound file. You can still edit the tracks in the open window.
- **Save Project As…** keeps the tracks, folders, effects and recording settings in a project. You can also choose **File → Save Project As…**. Later saves update the project package.
- **Cancel** goes back to the editor.

To skip this warning on this Mac, tick **Don’t show again** and finish the save. With the warning off, Command+S writes the mix. Use **AUdit → Settings → General → Reset Warnings** to bring back this warning and the VoiceOver shortcut warning.

The mix has a left and a right channel. If the original has more than two channels, AUdit asks before it saves stereo over that file. It asks even if you saved the **Save Mix** choice. Choose **Save Project As…** to keep the sound file and your editable sources. A mono source can stay mono. Keep all tracks mono, centred and at the nearest depth. Bypass all track and master inserts.

If you close a sound with tracks, **Save Project…** keeps them. **Close Without Project** goes to the usual audio save review if needed. **Cancel** goes back to editing.

macOS saves recovery copies as you work. A waveform copy keeps full sample precision, named markers and ranges, tags and artwork, even for an MP3. It also keeps the playhead, brackets and target channels. You can edit during the save. Those edits go into the next copy.

If macOS reopens a recovered sound, **Command+S** saves to the original file with its encoder settings. If you edited the MP3 samples, AUdit asks before it encodes them again. To keep named markers, choose **File → Save As…** and use a format such as WAV. An untitled sound asks for a filename. If you added tracks before the interruption, the copy opens with those tracks. Choose **Save Mix** to write the original sound file or **Save Project As…** to keep the tracks in their own project.

Choose **File → Save** or press **Command+S** to save a project. Choose **File → Save As…** to make another copy. A project package holds the audio, clip positions, routing and effect settings. Unchanged recordings can keep their source sample width. Processed audio keeps the editor’s full precision.

When you rename a track or change the mix, AUdit reuses the unchanged media. On the same APFS volume, it can clone the media without writing its samples again. If it cannot clone the media, it checks and copies them into the new package. You can move the whole package to another Mac.

AUdit remembers the format of a file you open. If the audio, markers and file information still match, Save copies the opened file. If you change the text tags or cover art alone, AUdit updates them and checks that the encoded audio still matches before replacing the file. You can undo back to the opened sound and its original file information, then save to restore the original bytes, even after another save.

After a sample edit, AUdit uses the current sample rate and channels. It keeps the source codec and sample format where it can, including integer or floating-point PCM and AAC or Apple Lossless in M4A. A normal save keeps the tags, front cover art and markers that the format supports.

To save an earlier edit, see [Browse and restore edit history](#browse-and-restore-edit-history). Save one version to a new file if you need both.

After a sample edit, AUdit must encode lossy formats again. For MP3 it reads the saved bitrate mode, target or variable quality when it can. For AAC it uses the closest supported rate to the saved or measured bitrate. Vorbis can give its nominal bitrate. For Opus and some MP3 files, AUdit uses the measured average as the target. A FLAC file has no record of its compression level. AUdit uses level 5 for an edit and keeps the source bit depth. The level affects the file size and time to save.

If AUdit cannot find or read a project’s audio, it lists the affected clips. Choose **Locate** for each source. Pick the original sound or the CAF from the project. AUdit imports it at the project rate. It checks the channels, length and clip ranges. Once you find each source, save to put the audio back into the package. An older project may have the clip ranges but lack the source channel count and full length.

Use a lossless format if you plan to save edits more than once. Each new MP3, AAC, Vorbis or Opus encode changes the signal. WAV, AIFF and FLAC keep named document markers. Large WAV files use RF64. Markers keep their sample frames, even past 4,294,967,295.

In a FLAC disc image, the marker editor shows native track indexes or indexes from a text cue sheet for one file. Move an index or trim the sound, then save to update the disc layout. New named markers are document markers. The source sheet gives the disc track identities. AUdit keeps native catalog numbers, ISRCs and track flags. CD tracks must start on 588-sample sectors at 44.1 kHz. Text cue times use 75 sectors per second.

Changes to tags or cover artwork keep the original embedded sheets, including text sheets for more than one file. AUdit asks before it writes over a file with a different sheet. It also asks if the disc layout cannot store your edit. The output format sets which tags and channel layouts the file can keep. AUdit prepares the audio before it replaces a file. It reports formats it cannot encode and files it fails to write.

To save several versions at once, choose **File → Export Audio…** and check the formats you need. See [Export one or more formats](#export-one-or-more-formats).

![Export Audio format list with WAV and FLAC checked for the same delivery.](images/export-formats.png)

## Share and work from Finder

To see where an open sound or project is saved, choose **File → Show Document in Finder**. From Finder, use **Open With → AUdit** on a sound file or double-click a project.

For a finished export, choose **Share…** beside the file in **Export Audio…** results. Pick a service from the macOS share picker.

You can share sound before you save the edit.

1. Mark the audio. Choose **File → Share → Share Selection…**. A project selection uses the marked range and chosen tracks. To share the whole project mix, choose **Share Project Mix…**.
2. Choose the format and settings, then choose **Prepare**.

   ![The Share sheet for audio, with Output encoding, Encoder Settings and Prepare.](images/share.png)

3. Check the file under **Ready to share** and choose **Share…**. If you change the encoder settings, prepare the file again.

For an editable copy of a project, choose **Share Project Archive…**. AUdit makes a ZIP with the project and its source audio. On the other Mac, open the ZIP and then open the `.auditproject` inside it.

To start a batch from Finder, create a shortcut in the macOS Shortcuts app.

1. Set the shortcut to receive **Files** from Finder and turn on **Use as Quick Action**.
2. Add **Process Audio Files in AUdit** and pass **Shortcut Input** to **Audio Files**. If needed, turn on the shortcut in the Finder extensions in System Settings.
3. Select one or more sounds in Finder. Run the shortcut from **Quick Actions**. AUdit opens **Batch Processing** with those sounds. Check the files, recipe and output folder before you start.

To check a project in Finder, select its `.auditproject` and press Space for Quick Look. It shows the saved length, rate, track and clip counts, and missing media. With VoiceOver, interact with the track list for details. Finder can also show the timeline in the thumbnail.

For sound in Quick Look, turn on **Settings → Files & Export → Include listening preview in saved projects** and save the project. The package keeps up to the first eight seconds of the saved mix. Use **Play Listening Preview** and **Stop Listening Preview**. To take the sound out of the package, turn off the setting and save again.

## Set encoder defaults for new files and exports

1. Open **Settings → Files & Export**. Choose a **File type**.
2. Set the options for that type. For example, choose **MP3**, **Constant bitrate** and **128 kbps**. New MP3 exports start at that rate. Choose **WAV** and **24-bit PCM** to set a WAV default.

   ![Files & Export settings with the default encoder options and WAV file type highlighted.](images/settings-files.png)

3. Choose **Reset One Option** and select a field to set it back to its factory value. The defaults apply to new files and later exports. An open file keeps its own save settings.

- **WAV and AIFF** support integer PCM at 8, 16, 24 or 32 bits, or 32- or 64-bit floating point.
- **FLAC** has an integer bit depth and a compression level from 0 to 8.
- **Apple Lossless** has integer depths of 16, 20, 24 and 32 bits.
- **MP3** takes a variable quality of 0 (highest) to 9, or a target for constant or average bitrate.
- **AAC** has a target bitrate and a quality setting.
- **Ogg Vorbis** takes a quality from −1 to 10 or a nominal bitrate.
- **Opus** takes a target bitrate and decodes at 48 kHz. With surround audio, Opus uses the source speaker positions. With independent inputs, AUdit keeps the channel order when you open and save the file. For players that need speaker channels, export a stereo copy.

Where the format allows it, choose **Match sound**, a supported rate or a mono or stereo layout. Turn on **Dither when reducing integer precision** to add triangular dither when reducing the bit depth. Set **Include text tags** and **Include cover artwork** for what you want to keep. WAV, AIFF and FLAC also have **Include markers**.

For a waveform with two or more inputs, choose **Stereo** for a left and right output. AUdit uses the speaker labels, sends centre dialogue to both sides and drops the low-frequency effects channel. Without labels it places the inputs on alternate sides. When more than one input goes to a side, AUdit scales their sum to leave room.

For separate mics, turn on **Assign input channels manually**. Set each input to **Left**, **Right**, **Both** or **Off**. Choose **Audition Stereo Downmix** to hear up to eight seconds. The choice applies to the highlighted format. A saved project keeps the layouts of its source files.

In the Save panel for a new file, **MPEG-4 Audio** can be AAC or Apple Lossless. To choose the codec, set **Settings → Files & Export → New M4A documents**. An open M4A file keeps its own codec on save.

## Export one or more formats

1. Choose **File → Export Audio…**. For a project, choose **Entire project**, **Selected tracks individually** or **Selected tracks as a mix**. A mix follows mute and solo, and uses master processing. Separate tracks use their own gain and effects. AUdit includes muted tracks you select for separate export. It skips empty tracks.

   ![Export Audio planner with WAV and FLAC selected and Verify Exported Files enabled.](images/export.png)

2. Choose the **Time range**.

   - **Whole duration** uses the whole sound or mix. For separate tracks, choose **End all files at the project end frame** to make files of the same length. AUdit fills the ends with silence or cuts effect tails at that frame.
   - **Between brackets** uses the marked frames and, in a waveform, the selected channels.
   - **Between markers** gives you **Starting marker** and **Ending marker**, or **Export each consecutive marker interval**. The start and end of the sound are in the list. Project cue times follow the audio to its current place in the timeline.
   - **Named ranges** lists saved ranges with boxes. Use **Select All Ranges** to check all of them. Use **Clear Range Selection** to start with none, then check the ones you want.

   Set brackets, markers or named ranges in the editor before you open Export.
3. In **Output formats**, check the formats you want to save. Click a format name to change its settings for this job. For example, you can check WAV and FLAC and still highlight MP3 to see its options. AUdit writes only the checked formats.
4. Choose the **Output directory** and type a **Name template**. The initial choices come from **Default output folder** and **Default file and folder pattern** in Files & Export. A slash makes a folder. AUdit adds the file extension.
5. Choose **Review Outputs**. Move through the list with the arrow keys. Check the paths, rate, layout, encoder options and conflicts. The review flags choices such as multichannel MP3. Use **Read Export Summary** to hear the source, range, formats, path and file counts. Use **Edit Options** to change a choice, then review again. Choose **Export** to write the files.

You can export healthy tracks while other media are offline. With a bracket, marker or named range, AUdit can skip offline regions outside the range on the same track. A track with depth can need earlier audio for reflections. A track or master plug-in can need audio beyond the range for a tail or look-ahead. If you must relink a source, the window names its track.

For example, use `{format}/{track_name}` and check WAV and MP3. For a track called “Voice”, this gives `WAV/Voice.wav` and `MP3/Voice.mp3`. AAC and Apple Lossless both have the suffix `.m4a`. This pattern puts them in AAC and ALAC folders.

### Build file and folder names

- **`{format}`** uses the format, such as `WAV`, `MP3`, `AAC` or `ALAC`.
- **`{project_name}`** uses the project or sound name without the file extension.
- **`{track_name}`** uses the track name for a track export. For a whole sound or mix, it uses the document name. A marked waveform adds “Selection”. A mix of selected tracks adds “Selected Mix”.
- **`{track_number}`** uses the track’s place in project order, starting at 1. A single mix or waveform uses 1.
- **`{marker_name}` and `{marker_number}`** use the first marker’s name and its place in the list of intervals, starting at 1. Outside a marker range they use `Whole` and `1`.
- **`{range_name}` and `{range_number}`** use the named range and its place in time order, starting at 1. Outside a named range they use `Whole` and `1`.

The names start inside the output folder. Use **Conflicting names** to handle files on disk and duplicate names in the batch. **Number** adds a number at the end of a name. **Skip** leaves the existing file alone. **Stop** makes you fix the conflict before you can export. Use **Refresh** to check the folder again. If AUdit cannot find the saved folder, choose one. AUdit checks again when it puts the files in place so a file that appears while it encodes stays safe.

AUdit checks the staged files before it puts them in place. If that step fails or you cancel, AUdit removes files this job wrote. The results list skipped files. Choose a finished path to show it in Finder.

For one output at an exact path, choose **Export One File As…**. The Save panel lets you confirm if you want to replace a file. To save the marked span and channels of a waveform, choose **File → Save Selection As**. Use **Encoder Settings…** to change the options for that file.

### Listen to an encoded preview

For AAC or MP3, choose **Play Original** or **Play Encoded** under encoder settings. Both use the current channels and rate and play up to the first eight seconds. **Play Encoded** encodes and then decodes that span. Switch while the sound plays to compare at the same point. For a job with more than one source or range, choose a **Preview source** first. Use **Stop Preview** to stop. You can also compare from **Encoder Settings…** when you save a waveform selection.

### Choose an encoder for a delivery

To set future defaults, open **Settings → Files & Export** and choose a **File type**. To set one export, select the format’s name in **File → Export Audio…**. For a single file, such as **Save Selection As…**, choose **Output encoding** and **Encoder Settings…**. Make the change and choose **Done**. A change to the encoding loads the saved defaults for that format.

- **Sample rate** sets frames per second. It starts at **Match sound**. WAV, AIFF, FLAC, Apple Lossless and Vorbis offer 8, 11.025, 12, 16, 22.05, 24, 32, 44.1, 48, 88.2, 96, 176.4 and 192 kHz. MP3 uses those rates up to 48 kHz. AAC uses them up to 96 kHz and adds 64 kHz. Opus shows **Decoded sample rate** as 48,000 Hz. For a 96 kHz sound going to an MP3 player, choose 44,100 or 48,000 Hz in the MP3 options.
- **Channels** starts at **Match sound**. **Mono** mixes to one channel. **Stereo** makes a left and right pair. With two or more waveform inputs, Stereo shows the routing choices. Use **Audition Stereo Routing** for two inputs and **Audition Stereo Downmix** for more than two. Use **Stop Downmix Audition** to stop. A change to an option or range stops the preview. Check the channel choices again if you switch between the whole sound and a range that uses other channels.
- **Sample format** starts at **Match source** for WAV, AIFF, FLAC and Apple Lossless. AUdit picks a depth the format can keep. New audio with no source depth starts at 24-bit integer. WAV and AIFF can store floating-point PCM. FLAC offers 8-, 16-, 20-, 24- and 32-bit integer PCM. Apple Lossless starts at 16 bits. Choose 32-bit float WAV for a float copy to use in another app, or 16-bit PCM when the recipient asks for it.
- **Dither when reducing integer precision** starts off and shows for sample formats that support it. Use it when you lower integer bit depth, such as 24-bit to 16-bit PCM. It adds low-level triangular noise when it rounds the samples. Float outputs have no dither switch.
- FLAC **Compression level** starts at 5. Use 0 for the fastest encode, or up to 8 for more compression. The decoded samples are the same at each level for the same sample format.
- **MP3 mode** starts at **Variable quality**, with **Variable quality** at 2. Lower values give higher quality from 0 to 9. **Constant bitrate** aims for a fixed rate. **Average bitrate** lets the rate vary around its target. Both show **Target bitrate**. For a service that needs a fixed rate, you can choose a constant 128 kbps.
- **Target bitrate** starts at **Automatic**, or **Use quality setting** for Vorbis. MP3 offers 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 192, 224, 256 and 320 kbps. AAC, Vorbis and Opus also list 384, 448 and 512. The encoder uses the target as a request. The result depends on the codec, channels and sample rate.
- AAC **Encoder quality** sets how much work the encoder does while it aims for the target bitrate. Choose **Minimum**, **Low**, **Medium**, **High** (the default) or **Maximum**. For Vorbis, set **Target bitrate** to **Use quality setting** to show **Vorbis quality**. It starts at 5.5 and goes from −1 to 10 in half steps. Higher values favour quality. Choose a target bitrate if the delivery calls for a nominal rate.
- **Include text tags**, **Include cover artwork** and, where supported, **Include markers** start on. Turn off a label to leave that data out. For example, turn off **Include cover artwork** to send speech files without pictures. In Settings, **Reset One Option** lists the fields for the chosen codec. Pick a changed field to restore its factory value.

### Review a delivery and resolve an unavailable Export button

The planner starts with **WAV** checked, **Whole duration** and **Conflicting names → Number**. With the app’s default folder setting, a saved sound starts in its own folder. For an untitled sound, choose a folder. To reuse a folder, open **Settings → Files & Export** and click **Choose…** by **Default output folder**. **Reset** takes you back to the app default. The factory **Default file and folder pattern** is `{format}/{track_name}`.

To make a file for each chapter, place a named marker at each chapter start. Open **Export Audio…**, choose **Between markers** and turn on **Export each consecutive marker interval**. In **Name template**, enter `{project_name}/{marker_number} - {marker_name}`. Check a format and review the list. If the first marker comes after the start, the sound before it makes its own file. Add `{format}/` at the start of the template for a folder per codec.

To make stems that line up, select the tracks in project order. Choose **File → Export Selected Tracks…**, set **Whole duration** and tick **End all files at the project end frame**. Use `{project_name}/{track_number} - {track_name}`. Choose a lossless format and check the output paths. The number is the track’s place in the project. For a combined submix with master processing, choose **Selected tracks as a mix**.

In **Review Outputs**, use the status to find what needs a change.

- **Ready** means AUdit can write the file. **Numbered** adds a suffix such as “ (2)”. **Skipped** leaves a file alone. **Conflict** blocks the export. Use **Edit Options** to change the naming rule or template. Use a path within your output folder. Use one slash between names. Leave off the first and last slash and the file extension.
- **Encoder settings need attention** means the chosen options cannot encode this source. Choose **Edit Options** and highlight the format. Change the field named in the review. For example, choose **Stereo** or **Mono** for a multichannel MP3, or choose a rate that MP3 supports. FLAC, Vorbis and Opus take up to eight channels. If AUdit needs an offline recording, locate it in the project and try again.
- If a folder or filename changed outside AUdit, choose **Refresh**. If the folder is unavailable, choose **Choose Folder…**. The job needs at least one file it can write and no errors that block export.
- **Read Export Summary** speaks the review with VoiceOver on or off. **Cancel** stops a job. When it finishes, activate an output path to show it in Finder or choose **Share…** beside a finished file. **Close** closes the planner.

### Verify exported files

In **Export Audio…**, highlight a checked format and choose **Delivery Specification…**. Enter what you need to check. Leave a field blank to skip that check. AUdit tests the files it writes. Set the encoder options and adjust levels before you export.

- **Required sample rate (Hz)** and **Required channel count** check the decoded rate and layout. For stereo at 48 kHz, enter 48000 and 2.
- **Target integrated loudness (LUFS)** takes −70 to 0. Once you enter a target, **Loudness tolerance (LU)** takes 0 to 20. Leave it blank to allow up to 1 LU on either side of the target.
- **Maximum true peak (dBTP)** takes −70 to +12. To keep the decoded true peak at or below −1 dBTP, enter −1.

Choose **Save Specification** to save the values for that format and return to the planner. **Reset Specification** clears the fields. To clear the saved values, choose **Save Specification** after a reset. **Back to Options** leaves the saved values as they were.

Turn on **Verify Exported Files** before you export. It starts off each time you open the planner. After the export, **Verification Results** shows the measured format, channels, length, integrated loudness and true peak. WAV, AIFF and FLAC can also show marker checks. AUdit checks that the file matches what you asked it to write. If a reading is missing, the report says why. If you stop the checks, AUdit keeps the files and the results so far.

If a flag has a time, select the file and choose **Play Flagged Passage**. You hear that spot in the exported sound. Choose **Stop Flagged Passage** to stop. Choose **Go to Source Passage** to go to the same spot in the document. This needs the original source and its export mapping. Choose **Back to Options** to return to the planner. Choose **Verification Results** to read the report again.

## Settings reference

Choose **AUdit → Settings…** or press **Command+Comma**. Pick a pane in the sidebar or type a task or label into **Search settings**. Press Return for the first match, or pick a row. Each row shows where the setting lives and, when available, its current and default values. Set [automatic update checks](#check-for-updates) in the **AUdit** menu in direct downloads that support updates.

AUdit moves focus to the setting or to the choice that makes it available. **Show changed settings** lists choices that differ from the defaults. **Reset Setting** lets you pick one change in the open pane. **Reset Section** resets all changes in that pane. If the reset menu is empty, the values match the defaults.

![Settings sidebar, search field and Editing pane with the Selection edges options highlighted.](images/settings-editing.png)


### General

- **When opening AUdit without a document** starts at **New sound**. You can choose **New project**, **Open a file** or **No document**. The File menu can still open any supported sound or project.
- **Initial keyboard focus** starts at **Editor**. Focus goes to the waveform or track lane. Choose **First available control** to use the window's tab order. An empty project starts at the Tracks control.
- **Warn before saving a layered sound as a mix** asks what to save before Save writes the mix to the open audio file. Choose **Save Project As…** in the warning to keep the tracks.
- **Warn about VoiceOver shortcut conflicts** asks before you set a Control–Option chord that VoiceOver might use. **Reset Warnings** turns both warnings back on after you tell AUdit to remember your choice.

### Editing

- **Snap selection brackets to the nearest zero crossing** moves a waveform bracket to a crossing when you set it. It starts off so the mark stays at the playback frame. **Zero-crossing search radius (ms)** starts at 10 and accepts 0.1–100 ms. A small radius keeps the mark close to the frame you choose. **Reference channel** uses the first selected channel by default. You can choose a channel by number. The snap commands use both settings even when the switch is off.
- **Snap selection to nearby markers** starts off. Turn it on to snap to a marker within eight points of the pointer as you drag a waveform range or bracket. A diamond marks the snap point. If both snap switches are on, the nearby marker wins. Bracket shortcuts still use the zero-crossing setting.
- **Close gap after Cut or Delete** moves the rest of the audio on the affected tracks or channels to fill the gap. Turn it off to keep that sound in place. Preview Cut uses this choice in sounds and projects.
- **Select all tracks when opening a project** starts off. Turn it on to start with all tracks selected. This lets you edit a set of mic tracks as a group. Narrow the track selection to edit one speaker.
- **Set start with primary click and finish with secondary click** changes the two mouse buttons to bracket controls. Control-click opens the waveform action menu in this mode.
- Under **Selection edges**, set a step for **Fine nudge** and one for **Coarse nudge**. **Fine nudge units** starts at **Time interval**. **Fine nudge interval** offers **0.0001 seconds**, **0.01 seconds** (default), **0.1 seconds**, **1 second**, **10 seconds** and **1 minute**. Time steps round to whole frames and move at least one frame. Coarse nudge starts at 10% of the view. For either step, **Percent of view** changes the step with zoom. **Seconds** and **Milliseconds** let you pick a time step. **Sample frames** moves by the number of frames you set. AUdit keeps the amount you set in each unit.
- **Preview range units** starts at **Sample frames** in the preview range dialog. Choose **Seconds** to type a time. **Show preview range on waveform** starts on. It draws a dashed outline once you set the range.
- **Show unavailable commands** starts on. Turn it off to show just the commands you can use in **Run Command**. **Show command shortcuts** starts on and shows the active keys in the list.

### Transport

- **Bracket preview (seconds)** sets how much audio you hear before a bracket or around a loop point. It starts at 3 s. **Use bracket preview duration on both sides of a cut** makes Preview Cut use that time on each side. Turn it off to set **Before cut (seconds)** and **After cut (seconds)**. Try 0.5 s before and 2 s after to hear how a sentence picks up after the cut.
- **Possible abrupt join threshold (dBFS)** starts at −24 dBFS. The cut report checks the sample on each side of the join. Lower the threshold to flag a smaller jump between the samples.
- **Seek distance** sets the arrow key step and starts at 10% of the view. **Skip distance** sets the Skip step and starts at 5 s. Set either in percent of view, seconds, milliseconds or frames. The jumps in **Controls → Navigate** keep the times in their names.
- **Rewind and fast-forward when paused** offers **Hold to wind**, **Jump one step silently** and **Keep winding**. Use Hold or the silent step to land paused. With Keep winding, press Play or Pause when you get to the point you want. **Rewind speed** and **Fast-forward speed** each start at 3×. Either can go from 0.125× to 16×.
- **Play 1**, **Play 2** and **Play 3** each play a range of their own. They start at **Entire file**, **Selection** and **Continue to end**. Set **loop passes** for each. It starts at one and accepts 0–999. Zero loops until you stop it. See [Transport and playback ranges](#transport-and-playback-ranges) for the rest of the choices.
- **Use Record Dictation for the waveform Record button** makes the button punch in at the playhead. It starts with the source chooser for an ordinary take. You can use either command in **Controls**.

### Display

- **Transport** puts the waveform controls at the **Bottom** or **Right side**. Choose **Hidden** to hide them. Right side uses the bottom when the window is too narrow. You can still use the **Controls** menu and its keys. **View → Show Transport Controls** toggles the controls in both kinds of document. If the waveform layout is Hidden, turning this on shows the controls at the bottom. **View → Show Selection Controls** toggles the Selection strip on its own. A saved waveform layout keeps both choices.
- **Automatically tile document windows when a document opens or closes** arranges eligible editor windows on the same screen. **Show full-file overview** and **Show level meter** show the overview strip and source meter. Both start on.
- **Waveform** sets the colour of the wave. **Selection** colours the marked range. Pick Jade, Blue, Amber or Monochrome. **Channel arrangement** stacks channels in lanes or draws them on top of each other. **Time ruler** shows minutes and seconds, seconds or frames. Hide the **Amplitude ruler** or use a linear or dBFS scale.
- **Editor text size** starts at **Standard**. **Large** and **Extra Large** scale rulers, track and meter labels, readouts and transport controls. **Transport button labels** offers **Automatic**, **Icons** and **Text and Icons**. Automatic shows text at the two larger sizes when there is room.
- **High-contrast editor guides** draws stronger lines for the playhead, brackets, focus and ruler. It starts off. The Mac's Increase Contrast setting can turn this on. **Differentiate waveform channels by pattern** gives each overlaid trace its own line style and adds a legend. It starts off. The Mac's Differentiate Without Color setting can turn this on. With patterns on, more than four channels go in separate lanes.
- **Always show numeric meters** starts off. Turn it on to read the held peak in dBFS at the standard text size. Both large text sizes show the value. The bar shows the current level. VoiceOver reads both. **Show clipping indicators** starts on. A **CLIP** label and the held value show when a channel reaches full scale.
- In a project with several tracks, **View → Track Header Controls…** sets what shows in expanded headers. **Mute**, **Solo**, **Arm for recording**, **Track Settings** and **Level meter** each start on. These choices apply to all project windows. See [Choose which controls appear in track headers](#choose-which-controls-appear-in-track-headers).
- **Open documents at a fixed zoom** uses **Opening view (seconds)** when you open audio. It shows ten seconds by default when on. Turn it off to see the whole file. **Playhead scrolling** starts at **Editor default**. This turns pages in a waveform and centres the playhead in a project. You can choose **Turn pages**, **Centre when playhead leaves view** or **Keep view still**. Keep the view still to look at one passage while you hear another.
- **Overview height** fits the space or uses 22, 36, 48, 64 or 96 points when there is room. **Selection bracket thickness** spans 1 to 4 points. Pick a **Start bracket colour**. The **Finish bracket colour** can match it or use its own colour.
- **Channel meters** shows **Sample peak** for the largest sample, or **Root mean square** for average energy. **Source meter floor** sets the bottom of the scale from −24 down to −120 dBFS. **Source peak hold** keeps the highest peak for 1, 3, 5 or 10 seconds, or **Until reset**. **Reset source peak hold when playback stops** clears the value on Stop. Use **View → Reset Source Peak Hold** to clear it at any time. These choices change the meter display. Your audio stays the same.
- To save a layout, make the document active and set up its toolbar and window. Type a **Layout name** in Settings and choose **Save Layout**. Use the same name to update it. **Restore Layout** opens a saved layout by name. To use **Remove Layout**, type or restore the name first.

### Shortcuts

- **Preset** picks the active keys. AUdit starts with **Default**. **Search commands or shortcuts** finds an action by name or key. **Refresh Controls** finds controls in open windows and sheets.
- **Add Shortcut…** gives the action another key. **Edit Shortcut** changes an assigned key. **Remove Shortcut** drops the key you pick. Record a shortcut or choose the **Key** and check its modifiers. Each slow playback command has a **Held Key** picker. The factory keys use **K** as the held key. Choose **None** to start slow playback with one shortcut. See [Use VoiceOver and customise shortcuts](#use-voiceover-and-customise-shortcuts) for conflicts and macOS keys.
- **Manage → Duplicate Preset…** copies the keys under a new name. **Restore Default Preset** picks the shipped keys. **Export Preset…** saves the current set to a file. **Import Preset…** opens a preview of a saved set. **Apply Preset** makes it active. If an old custom preset has the same name as Default or another preset, AUdit adds “(Custom)” and a number if it needs one.
- **Manage → Warn About VoiceOver Shortcuts** has the same effect as **Warn about VoiceOver shortcut conflicts** in General. It starts on.

### Accessibility

- **Show help tags** starts on. Point at a control or command to see a short note. Turn it off to hide the tooltips. VoiceOver can still read control names and values.
- **Enable Edit Status readout** starts off. Turn it on to use **Window → Show Edit Status** or assign it a key. **Update Edit Status during playback** starts off so you can read a fixed set of values in speech or Braille. Choose **Refresh** to get the current state. Turn on updates to follow playback. **Edit Status positions** starts at **Time** and can use **Sample frames** for the playhead, range and length.
- In **Transport state**, choose **Stopped**, **Paused**, **Playing**, **Winding** or **Recording**. Each has its own switches. **Markers added** confirms markers you set at the playhead or brackets in a waveform. It starts off in each state. **Selection start** and **Selection finish** confirm the marks. **Deletion** confirms when you delete a range. **Playhead movement** reports a seek. **Transport changes** names starts, stops and pauses. **Clipping** warns when a peak hits full scale. **Meter readings** gives the level at set times. The factory switches confirm brackets and deletion in all states. They report playhead moves when paused or stopped. **Hear Announcement Example** gives samples for the chosen state.
- **Include times when setting brackets or markers** adds the time or frame to those messages. **Held seek announcements** can speak the first and final frames or add a reading every 0.25, 0.5, 1 or 2 seconds. **Meter reading interval** is 0.5, 1, 3, 5 or 10 seconds when spoken meters are on. **Repeat clipping warnings** gives one warning until reset or repeats it every 1, 3, 5, 10 or 30 seconds. Turn on Clipping or Meter readings in the state in which you want to hear it.
- **Spoken positions** starts at **Seconds**. Choose **Sample frames** to hear frames. For seconds, **Maximum decimal places** starts at 3 and can go from 0 to 6. **Speak Marker**, **Speak Track** and **Speak Channel** start off. Turn on the details you want when they are available. The order starts as Time, Marker, Track, Channel. Use **Move … earlier** and **Move … later** to change the order. **Hear Example** lets you check it.
- **Activity threshold** starts at −60 dBFS. The waveform overview uses it to find the first or last active sample. Set it lower to find soft sounds. **Hear Waveform Example** gives a sample. Find Audio and analysis use their own limits.
- **Tools → Read Aloud** reads values when you ask. **Read Playhead**, **Read Selection Start**, **Read Selection Finish** and **Read Selection Length** give the position or length. Use **Read Selected Channels** to hear the chosen waveform channels. **Read Channel Levels** reads waveform source levels or the project master and selected tracks. It reads the available levels for selected inputs while you record or check them. **Read Selected Tracks** names the chosen project tracks. **Read Clip at Playhead** describes a clip or gap on the focused lane. **Read Edit Target** reads the edit target and the marked range.
- Waveform VoiceOver actions include **Play or Pause**, both bracket marks, **Play Selection**, **Preview Cut** and readings for the playhead, length and channels. A project track has a **Preview Cut** action when the edit range and tracks allow the cut. It has **Clip Settings…** when the playhead is in an editable clip on the lane. The waveform action menu works at the current position. **Full File Overview** describes the whole file. **Waveform Editor** describes the part in view.

### Analysis

Open **AUdit → Settings…** and choose **Analysis**. Set where the pane goes, what a search finds and how a finding sounds. Run the check again after you change a threshold.

#### Editor pane, VoiceOver and finding auditions

- **Always place analysis below the editor** starts off. When the window has room, the pane goes beside the editor. The small layout uses a strip under the editor. Turn on the switch to use the strip at all sizes.
- **Show finding ranges on waveforms and tracks** starts on. Pick a finding to see its span on the waveform or timeline. Turn it off to hide the spans. Use the finding's selection command to set the edit brackets.
- **Announce completed analyses** starts on. VoiceOver says when the work is done and how many results it found. Turn it off to check the list on your own.
- **Start auditions with Dialogue Focus** starts off. Turn it on to bring speech forward as you listen to a finding. It changes what you hear in the audition. Your recording stays the same.
- **Lead-in (seconds)** and **Lead-out (seconds)** both start at 0.3. Set either from 0 to 10 seconds in tenths. An audition plays that much sound on each side of the finding if the file has it. A loop plays the finding alone. For a cut-off syllable, try 1 second before and 0.5 seconds after. This lets you hear the start and the next word.

#### Search and repeated takes

- **Sound similarity processing** sets which hardware Core ML can use to search by an example sound. **Automatic** is the default. Pick **CPU and Neural Engine**, **CPU and GPU** or **CPU only** to limit what it uses. Use CPU only to see if the GPU affects the search.
- **Sound similarity** sets the least score a sound match needs. It starts at 65%. **Topic similarity** sets the least score for a match to the meaning of a phrase in a transcript. It starts at 45%. Both run from 0% to 100% in steps of 5%. Raise the score to get fewer weak matches. Lower it if a match is missing, such as two takes of a door sound.
- **Minimum repeated words** starts at 3. Set it from 2 through 8. A repeated take needs that many words in a row to match. Try 5 if “and then we” shows up too much.
- **Ranked search results** caps the ranked list for a sound or topic search. It starts at 24 and accepts 1 through 200. Set a higher cap to see more hits in a long session. Each match still needs to pass the chosen score.

#### Recording quality

- **Loudest passage window (seconds)** sets the span of each check for the loudest sound. AUdit ranks spans that overlap by the mean-square level of the chosen channels. It starts at 0.4 seconds. Set 0.05 to 10 seconds in steps of 0.05. Use a short span for a loud syllable. Try two seconds for a loud phrase.
- **Minimum pause (seconds)** starts at 2.0 and accepts 0.1 to 60 in tenths. **Quiet passage ceiling (dBFS)** starts at −50 and accepts −90 to −12 in steps of 1. A quiet passage needs to stay at or below that RMS level for the set time. If the noise floor is near −45 dBFS, try a ceiling of −42 and a minimum of 1 second. Listen to the matches. Raise the minimum to skip short breaths.
- **Minimum dropout (milliseconds)** starts at 5 and accepts 1 to 500. A dropout may be a run of digital zeros between samples you can hear on the same channel. The check looks for gaps of up to half a second. Lower the setting to find short gaps, or raise it to skip them.
- **Minimum consecutive full-scale frames** starts at 1 and accepts 1 to 128. A channel must hit or pass full scale for that many frames in a row to make a finding. Use 1 to catch a lone sample. Try 3 or 4 to look for flat tops.
- **Significant level change (dB)** starts at 9 and accepts 1 to 60. A change in RMS level of this size can flag a rise, a fall or a fade. Lower the setting to find smaller changes.
- **Channel imbalance (dB)** starts at 6 and accepts 1 to 60. For two channels, AUdit checks if one stays that much louder for at least half a second. A lower value can help compare two mics meant for the same sound. Listen first if the source might sit off centre by design.

#### Speech and captions

- **Transcription language** starts with the Mac's locale. Choose the language and region you hear in the file. The list shows the speech options for this Mac.
- **Translation language** starts at English. Choose the language you want for draft captions. For a French interview with English captions, choose French for the source and English here.
- **Speech detection sensitivity** offers **Low**, **Medium** and **High**. It starts at Medium. Try High if the search misses soft speech. Use Low if it flags noise as speech.
- **Minimum sound confidence** starts at 60% and runs from 0% to 100% in steps of 5%. A sound needs that score to get a label. Raise it to drop weak matches or lower it to see more of them.
- **Room tone ceiling** starts at −35 dBFS. Set it from −90 to 0 in steps of 1 dB. A lower value finds quieter parts of the sound. When you need a noise sample, listen for breaths, speech or bumps before you choose it.
- **Live captions and history while recording** starts off. Pick the transcription language first. Turn this on before a supported take to get timed text and keep events such as pauses, markers, levels and warnings.
- **Follow playback in caption editor** starts on. See the caption at the point you hear in playback or an audition. Turn it off to hold your place while you edit text.
- **Use system caption appearance** starts on. Captions use the Mac's caption font, relative size, colours and opacity. Turn it off to use the app's body text.
- Open **On-device availability** to check **Speech language** and **Translation pair**. Pick a new language to refresh the status. Speech can show a model you have, a download, an on-device recogniser or a language the Mac can't use. Translation can show a pair you have or can download, a pair it can't use, or the same language on both sides. **Apple Intelligence** shows if it is ready or why it can't run. **Spatial Audio Mix** shows if this Mac can use it. **Musical structure** works on macOS 27. On an older system, it shows the required version.

### Audio Devices & Monitoring

**Playback device** sets where you hear the editor. **Input monitoring device** sets where you hear the live input. Each can use the Mac output or a named device. **Playback channels** and **Input monitoring channels** can use the device layout or a left/right pair. Use **Test Left** and **Test Right** for the route you want to check. **Device status** shows the name, sample rate and buffer. **Device-reported output latency** shows how much delay the device reports, in frames and milliseconds. Effects and other stages can add delay.

**Playback channel mode** changes how you hear a stereo sound or mix. **Stereo** uses left and right by default. **Mono** averages both and sends the result to both sides. **Left to Both** and **Right to Both** send one side to both. You can set this in **Controls → Playback Output…**. AUdit uses the choice when it fills playback buffers. Source audio, editing channels, exports and input monitoring keep their own routes.

**Requested buffer (frames)** can use the device setting or a power of two from 32 to 2048 frames. A small buffer can cut the delay. Raise it if the sound breaks up. AUdit asks for the buffer on the next playback or monitor start. It can affect other apps that use the device. **Use the Mac output when the chosen device is missing** falls back to the Mac output with its layout. If it is off, reconnect the device or choose one that is there. **Refresh Devices** scans the list again.

### Recording

- **Show AUdit Recording in the menu bar** adds the recording controls there. **Default Quick Record preset** picks the input, channels and sample rate for a quick take. Use **New Preset…**, **Edit Preset…** or **Delete Preset…** to manage the list. [Start a Quick Recording](#start-a-quick-recording)
- Open **Ordinary recording and new tracks** to choose the source, input channel and stereo pair if the source has one. In the waveform input chooser, **First channel** picks a physical input. **Record stereo pair** adds the next input. **Dictation** keeps its own route. Tracks that exist keep their **Track Settings → Source**. **Monitor hardware input on newly created tracks** sets live monitoring for new tracks.
- **Count-in** accepts 0–16 beats. Set zero to turn it off. **Tempo** shows when the count-in is above zero. It starts at 120 and takes 20–300 beats per minute. **Pre-roll (seconds)** plays up to 30 s of sound before the start of the take. Both Count-in and Pre-roll start at zero. Use Stop to cancel before the take starts.
- **Show recording countdown** starts on. For a count-in or pre-roll, the controls show the beats or time left. They show **Recording** when the take starts.
- **Record input warnings** starts on. It keeps the channel and take position when the input hits full scale, stays quiet or may drop out. It works with captions off. **Show live input warnings** starts on. It shows warnings in the controls as you record.
- **Quiet input threshold (dBFS)** starts at −60 and takes −100 to −20. An input below it counts as quiet. **Quiet input warning delay (seconds)** starts at 2 and takes 0.25–30. The channel must stay quiet that long for a warning. **Minimum live dropout (milliseconds)** starts at 5 and takes 1–500. It sets the least time a run of digital zeros between active samples needs to count as a possible dropout.
- **Take name prefix** sets the start of new recovery take names. **Recording folder** sets where they go. Pick a folder or choose **Reset** to use the default. The Recording and Storage panes share this setting.
- **Interface**, **Recording sample rate** and **Offset (frames)** set the input timing for each device and rate. Press Return in Offset to save the value. A number above zero puts the sound earlier. Zero keeps it where AUdit measured it.

### Files & Export

- **New M4A documents** starts at **AAC**. Choose **Apple Lossless** to use it when you save a new waveform as MPEG-4 Audio. An M4A you open keeps its codec.
- **Include listening preview in saved projects** starts off. Turn it on to save up to eight seconds of the mix for Finder Quick Look. The clip goes with the project when you share it.
- **Default output folder** sets the starting folder when you export in more than one format. **Choose…** picks a folder. **Reset** goes back to the default. **Default file and folder pattern** starts at `{format}/{track_name}`. A slash makes a subfolder. See [Export one or more formats](#export-one-or-more-formats) for the fields you can use.

#### Default encoder options

Choose a **File type** to set the defaults for new files and exports in that format. Change them for one job in the export window. **Reset One Option** puts back the factory value for the option you pick.

- **Sample rate** starts at **Match sound**. The list of rates depends on the format. Opus shows **Decoded sample rate** at 48,000 Hz. **Channels** starts at **Match sound**. Choose **Mono** or **Stereo** to change the output layout. See [Set encoder defaults for new files and exports](#set-encoder-defaults-for-new-files-and-exports) for how the app makes a stereo mix.
- **Sample format** starts at **Match source** for WAV, AIFF, FLAC and Apple Lossless. WAV and AIFF offer 8-, 16-, 24- and 32-bit PCM and 32- or 64-bit float. FLAC offers 8-, 16-, 20-, 24- and 32-bit PCM. Apple Lossless offers 16-, 20-, 24- and 32-bit PCM. **Dither when reducing integer precision** starts off. Turn it on to add triangular dither when you drop to a lower bit depth in an integer format.
- In FLAC, **Compression level** starts at 5 and goes from **0 (fastest)** to **8 (smallest)**. It changes how long it takes to write the file and its size. The decoded samples stay the same at a given sample format.
- **MP3 mode** starts at **Variable quality**. **Variable quality** starts at 2 and runs from **0 (highest)** to **9 (smallest)**. Choose **Constant bitrate** or **Average bitrate** to set **Target bitrate**.
- **Target bitrate** sets a rough data rate for formats that offer it. It starts at **Automatic** in MP3 bitrate modes, AAC and Opus. The encoder picks the rate in this mode. AAC has **Encoder quality** from **Minimum** to **Maximum**. It starts at **High**.
- In Ogg Vorbis, **Target bitrate** starts at **Use quality setting**. **Vorbis quality** then starts at 5.5 and takes −1 to 10 in half-point steps. Pick a bitrate to write at a nominal rate.
- **Include text tags**, **Include cover artwork** and **Include markers** start on. They keep those details in the output. You can keep markers in WAV, AIFF and FLAC.

### Multitrack & Templates

**Sound sample rate** and **Channels** set the format for new waveforms. They start at 44,100 Hz and mono. New sounds can have 1–32 channels. The rates are 8, 16, 22.05, 24, 32, 44.1, 48, 88.2, 96, 176.4, 192 and 384 kHz. In **Starting template → Empty project**, choose a **Project sample rate**. It starts at 48 kHz. Pick a named template to see its format and track count.

To save a setup, make its document active. Type an unused **Template name** and choose **Save Current Project as Template**. **Remove Selected Template** drops that setup from the list. A project made from it stays in its own document.

#### Clips & Markers

- **Starting browser filter** starts at **Clips and markers**. Pick **Clips** or **Markers** to see that type when the browser opens. Use the browser's **Show** picker to change the open list.
- **Browser sort order** starts at **Start position**. Choose **Track order** or **Name** to sort by one of those. **Browser time units** starts at **Minutes and seconds**. Choose **Sample frames** for the positions and lengths instead.
- **Focus search when opening Clips & Markers** starts on. Turn it off to focus the results if there are any. **Show Clips & Markers VoiceOver rotors** starts on. It adds Clips and Markers rotors for the results in view.
- **Show Clips & Markers beside the timeline when there is room** starts on. In a small window, the browser fills the editor. Turn it off to fill the editor in wide windows as well.
- **Marker audition length (seconds)** starts at 3 and accepts 1 to 30 seconds. It sets how much you hear from a marker. At the end of the file, you hear that much of the sound before the marker. An audition of a clip plays the whole clip.

### Effects & Plug-ins

![Effects & Plug-ins settings with the Effect preview options highlighted.](images/settings-effects.png)

Choose **AUdit → Settings… → Effects & Plug-ins** to set the length and start of effect previews. Choose how a built-in effect gets its first values and how a plug-in opens.

#### Effect preview and starting values

- **Preview duration (seconds)** starts at 8. Type a length from 0.001 to 3,600 seconds and press Return. The preview stops at the end of the selection. **Preview from** starts at **Selection start**. Choose **Playhead within selection** to hear a point in the range. Choose **End of selection** to hear the last part for the preview length. **Loop effect previews** starts off. Turn it on to repeat the span as you test changes. Try four seconds from End of selection for a long fade-out.
- **Show preview measurements** starts on. It shows **Measure A/B** in effect previews. **Include integrated loudness** starts on. It adds a LUFS reading when the analysis can give one. Turn it off to measure peak and RMS alone.
- Under **Starting values**, pick the built-in **Effect** first. **Start effect with** sets the choice for that effect. It starts at **Last applied values**. This uses the last values you applied, or the defaults if you have yet to apply the effect. **Factory default** uses the original values each time. You can choose a named preset from the factory or from those you've saved. If you use the same mic for many takes, save your settings as a preset in the effect window and pick it here.

#### Plug-in discovery and editors

- **Preferred editor** starts at **Vendor interface**. It asks the plug-in to open its own window. **Labelled parameters** gives names to the controls the plug-in makes available. Use it to reach those controls with the keyboard or VoiceOver.
- AUdit scans installed Audio Unit effects and the standard user and system VST3 folders. Choose **Add VST3 Folder…** to scan a folder of your own. Pick the folder that holds the plug-ins and choose **Add Folder**. Under **Folders**, choose **Remove** and its path to stop scanning it. Reconnect the drive or add the folder again if the list shows it as unavailable.
- **Rescan Plug-ins** updates the list. Wait for **Scanning plug-ins** to finish. Pick a name and format in **Scan results**. **Editor for this plug-in** starts at **Use preferred editor**. Pick **Vendor interface** or **Labelled parameters** for that plug-in. You can use the same labelled controls for most plug-ins and keep the maker's graph for an EQ.

### Generators

#### Generator defaults

Choose **Tone**, **Noise**, **Text to Speech** or **Silence**. AUdit uses valid changes as the first values for new generator sheets. You can change them for each use. The document's sample rate sets the highest frequency you can use in the sound you add or replace. **Reset Section** puts back the defaults and keeps your named punctuation presets.

- In **Tone**, **Duration (seconds)** starts at 1. **Waveform** sets the shape and starts at **Sine**. **Pulse width (%)** appears for Pulse and starts at 50. **Harmonic weights** appears for Custom harmonics and starts with `1 0.5@90 0.25`. **Frequency sweep** starts at **None**. Pick Linear or Logarithmic to set **Start frequency (Hz)** and **End frequency (Hz)**. They start at 440 and 880 Hz at a standard rate. **Starting phase (degrees)** starts at 0 and sets where in the cycle the wave starts. **Amplitude (dBFS)** sets the output level and starts at −12. [Generate a tone](#generate-a-tone)
- In **Noise**, **Duration (seconds)** starts at 1. **Noise colour** sets the shape of the spectrum and starts at **White**. Choose Custom spectrum to edit **Spectrum points**, which starts at `20@-12 1000@0` at a standard rate. **Source distribution** starts at **Uniform**. Gaussian puts more values near the centre. **Low cutoff (Hz)** starts at 0. Leave **High cutoff (Hz)** blank to use half the sample rate. **Random seed** starts blank for a fresh result. Set a seed to repeat the noise with the same settings. **Channel signals** starts at **Independent**. **Identical** uses the same noise on each target channel. **Peak level (dBFS)** starts at −12. [Generate noise](#generate-noise)
- In **Text to Speech**, **Voice** starts at **System default**. **Manage System Voices…** lets you add or remove voices in macOS. **Speaking rate** starts at 50% of the slider, **Pitch** at 1× and **Volume** at 100%. **Intonation** starts at **Natural**. Rising or falling phrase endings change pitch near a pause. **Punctuation** starts at **Speak none**. Choose **Speak some** or **Speak all** to hear marks by name. Turn on **Use punctuation for phrasing** to have the marks shape the speech too. Use **Punctuation list** and **Punctuation Lists…** to choose or edit the marks for Speak some. **Preview length (characters)** starts at 240 and takes whole numbers above zero. It sets how many characters from the start go to the voice for a preview. [Generate text to speech](#generate-text-to-speech)
- In **Silence**, **Duration (seconds)** sets the length of the silence. It starts at 1. [Insert silence](#insert-silence)

### Storage & Recovery

- **Scratch folder** holds files AUdit needs as it works. If the drive is missing, new work uses the Mac's temporary folder. **Recording folder** sets a place for takes you can recover. **Scratch disk** and **Recording disk** show free space. Use **Choose…** to set a folder. **Reset** puts back the default.
- **Minimum free space before recording (MB)** starts at zero and sets how much space a take needs before it can start. **Document recovery interval (seconds)** sets the macOS autosave delay. It starts at 60 and takes 5 to 3,600 seconds. Save the sound or project to keep a version of your work.
- **Keep archived take backups** can keep takes forever or for 7, 30, 90 or 365 days. AUdit checks the archive copy before it moves an old take to the Trash. **Review Recoverable Takes…** opens the list. Pick a take to see the choices it supports. These are **Audition**, **Recording History…**, **Restore to Project…**, **Archive Take…** and **Reveal in Finder**. **Recording History… → Show events** filters the log. Pick an event and choose **Audition Event**. Use **Stop Audition** or **Done** to stop listening.

## Common editing and delivery workflows

### Clean an interview without moving the music

1. Import the interview and music on separate tracks. Click the interview track and drag across a short stretch of room tone from the same mic. Choose **Edit → Copy** or press **Command+C**.
2. Drag across the cough and leave a little room tone on each side. Check the track, channels and time range in **Read Edit Target**. Open **Effects → Processing → Censor Tone…** and choose **Presets → Overwrite with clipboard**. If your copy is short, it repeats to fill the gap.
3. Turn on **Preview with project mix** and click **Preview**. Listen at both edges. Use **Transition (ms)** to set how long the copy blends with the source at each side. When the join sounds right, click **Apply**. The music stays in time. **Edit → Undo** brings back the cough.
4. To leave a silent gap, mark the sound and choose **Edit → Replace → Selection with Silence**. For steady hum or hiss, copy a noise sample with **Effects → Copy Noise Profile**. Then mark the sound you want to clean and open **Noise Reduction…**.

Save the project when the mix is ready. Export a copy for your listener. [Export one or more formats](#export-one-or-more-formats)

### Assemble an audiobook chapter

1. Open the narration. Choose **Analysis → Show Analysis Pane** to transcribe it and look for repeats by their words. To find the next passage after a long gap, use **Controls → Navigate → Find Audio…**. Play the takes before you set either bracket.
2. Mark a take to drop. Click **Preview Cut**, listen to the join, then cut. Use **Blend at Bracket…** if the join clicks. Place a named mark at each chapter edge with **View → Markers → Add or Move Marker…**.
3. Compare chapter levels in **Tools → Amplitude Statistics…** or the Loudness effect. Set the target for your delivery if you have one. Preview the change and measure again after you apply it.
4. To write a file per chapter, open **Export Audio…**, choose **Between markers** and turn on **Export each consecutive marker interval**. A name such as `{marker_number}-{marker_name}` keeps them in order.

### Prepare tracks for someone else's mix

1. Select the tracks to send. Choose **File → Export Selected Tracks…**. Set **Selected tracks individually** and **Whole duration**.
2. Turn on **End all files at the project end frame** for stems that start at time zero and end together. Set the rate, sample format and channels you need. Check the file list in **Review Outputs** before writing.

Each file uses the track’s processing. For dry takes, bypass the inserts and check track gain, pan and depth. You can also get the original input back from **Review Recoverable Takes…**. Keep the project if you will need the arrangement again.

### Make a listening copy and a preservation copy

1. Open **File → Export Audio…** and choose the whole sound or project. Tick two formats such as FLAC and MP3.
2. Click the FLAC row to set the sample format, compression and which marks to keep. Click MP3 to set its rate or quality, tags and artwork.
3. Pick a folder. Use a name like `{format}/{track_name}` for a folder per format. Open **Review Outputs** to see where the files will go. For your next edit, go back to the lossless source or the project.

### Repair one microphone in a multichannel file

1. Open the file as a waveform. Choose the mic in **Select Channels…**. Listen for the fault or choose **Analysis → Run Analysis → Recording Quality**. For a clipping finding, use **Repair Clipping…** to hear the fix before you apply it.
2. To make a repair by hand, mark just what needs work. Check the target in the effect panel. Preview with the other channels, then apply. Use **Select All Channels** before you listen to or export the full sound.
3. To mix separate mics to stereo, open **Export Audio… → Channels → Stereo → Assign input channels manually**. Set each mic to **Left**, **Right**, **Both** or **Off**.

### Produce a timed transcript and a plain text script

For text with times, choose **Analysis → Timed Captions…** and run transcription. Click a row and listen to check it. Fix the words and export as SubRip or WebVTT. Use translation and bilingual export if you need two languages.

For plain text, open **Tools → Transcribe Audio…** for the whole file or a selection. Click **Save Text**. To turn a script into a new sound, open **Tools → Speech Converter…**, choose a voice and rate and create the sound.

### Check an edit without speakers

Set your marks with the position or selection fields. Choose **Sample frames** and enter the bounds. If you use VoiceOver, **Read Playhead**, **Read Selection Length** and **Read Edit Target** give the edit details. The waveform also reads peak and activity. **Tools → Amplitude Statistics…** gives peaks, offsets and level for each channel.

Open **Tools → Compare Files…** to check a lossless copy against its source. Compare rates, channel counts, lengths and samples. Two files can have the same samples and still have different tags or cover art.

![Compare Edit beside a waveform. The panel shows the two edges and the Close Gap and Apply Edit controls.](images/edit-comparison.png)

### Recover a project with missing media or effects

1. Open the project and look at **Missing project media**. Click **Locate** and choose the original file or collected CAF. Repeat for the other missing files and save the project. If you need just the tracks you can still play, select those tracks and a range. Check **Review Outputs** for any source files the export needs.
2. Expand **Unavailable plug-ins** to see the track or master slot for a missing effect. Install it and click **Recheck Plug-ins** or choose **Mix → Recheck Project Plug-ins**. You can also open its chain and bypass it. Play the track to check the result before you export.

## Default keyboard shortcuts

These keys come with AUdit. To add a key, find the command in **AUdit → Keyboard Shortcuts…**, select it and click **Add Shortcut…**. The table uses names from that list. In **Tools → Generate**, the names are shorter. Look for **Tone…**, **Noise…** or **Text to Speech…**.

![Keyboard Shortcuts showing assigned bindings at the right of the command list and controls for adding or editing a binding.](images/settings-shortcuts.png)


### Documents, windows and Help

| Command | Shortcut |
| --- | --- |
| New Sound | Command+N or Control+N |
| New Project | Command+Shift+N |
| Open… | Command+O or Control+O |
| Save | Command+S or Control+S |
| Save As… | Command+Shift+S |
| Close Window | Command+W or Control+F4 |
| Settings… | Command+, |
| Check for Updates… | unassigned in direct downloads set up for updates |
| Automatically Check for Updates | unassigned in direct downloads set up for updates |
| Run Command… | Command+Shift+P |
| Show Edit Status | Control+Shift+I |
| Next Sound Document | Control+F6 |
| Switch Between Waveform and Control | Option+F6 |
| Control Window | F11 |
| AUdit Help | F1 |
| Hide AUdit | Command+H |
| Hide Others | Command+Option+H |
| Minimise | Command+M |
| Quit AUdit | Command+Q |

### Transport and recording

| Command | Shortcut |
| --- | --- |
| Play or Pause | Space |
| Play | Press and release K |
| Pause | F7 |
| Stop | F8 |
| Stop and Return | unassigned |
| Rewind | J or F5 |
| Fast Forward | L or F6 |
| Slow Playback Forward | Hold K and press L |
| Slow Playback Backward | Hold K and press J |
| Play 1 | F2 or Control+Space |
| Play 2 | F3 or Shift+Space |
| Play 3 | F4 |
| Play from Pointer | H |
| Play Selection | Control+[ |
| Play One Second Before Playhead | Option+[ |
| Play One Second After Playhead | Option+] |
| Audition Around Playhead | unassigned |
| Preview Cut | Option+P |
| Preview Before Start | Shift+Option+I |
| Preview Before Finish | Shift+Option+O |
| Play from Selection Finish | Control+] |
| Decrease Playback Speed | Shift+J |
| Normal Playback Speed | Shift+K |
| Increase Playback Speed | Shift+L |
| Record… | F9 |
| Record in Selection… | Control+F9 |
| Pause or Resume Recording | Control+F7 |
| Stop Recording | Control+F8 |

### Seek, mark and select

| Command | Shortcut |
| --- | --- |
| Seek Backward | Left |
| Seek Forward | Right |
| Seek One Page Backward | Page Up |
| Seek One Page Forward | Page Down |
| Go to Position… | Control+G |
| Go to Beginning | Command+Home or Control+Home |
| Go to End | Command+End or Control+End |
| Go to Selection Start | Home |
| Go to Selection Finish | End |
| Set Selection… | Shift+E |
| Select All | Command+A or Control+A |
| Set Selection Start | [ or I |
| Set Selection Finish | ] or O |
| Nudge Start Earlier | Shift+[ or Shift+Left |
| Nudge Start Later | Shift+Option+[ or Shift+Right |
| Nudge Finish Earlier | Shift+] or Control+Shift+Left |
| Nudge Finish Later | Shift+Option+] or Control+Shift+Right |
| Snap Start to Zero Crossing | unassigned |
| Snap Finish to Zero Crossing | unassigned |
| Snap Both Brackets to Zero Crossings | unassigned |
| Move Start to Beginning | Shift+Home |
| Move Start to Finish | Shift+End |
| Move Finish to Start | Control+Shift+Home |
| Move Finish to End | Control+Shift+End |
| Select Visible Range | Control+W |
| Previous Selection | Shift+Backslash |
| Store Selection Range | Shift+M |
| Recall Selection Range | Shift+R |

### Clipboard, edit and tracks

| Command | Shortcut |
| --- | --- |
| Undo | Command+Z or Control+Z |
| Redo | Command+Shift+Z or Control+Y |
| Cut | Command+X or Control+X |
| Copy | Command+C or Control+C |
| Paste | Command+V or Control+V |
| Delete Selection | Backspace or Forward Delete |
| Cut in All Tracks | Command+Option+X |
| Delete in All Tracks | Option+Forward Delete |
| Trim to Selection | Control+T |
| Trim Silence… | Control+Backspace |
| Paste at File Beginning | Control+B |
| Paste at File End | Control+E |
| Paste at Selection Finish | Control+F |
| Paste into New Sound | Control+P |
| Mix Clipboard | Control+M or Control+Shift+Insert |
| Overwrite with Clipboard | Control+K |
| Replace with Clipboard | Control+R |
| Crossfade Clipboard… | Control+D |
| Select Previous Track | Option+Up |
| Select Next Track | Option+Down |
| Extend Track Selection Up | Option+Shift+Up |
| Extend Track Selection Down | Option+Shift+Down |
| Toggle Focused Track Selection | Option+Space |
| Select Only Focused Track | unassigned |
| Track Settings… | Command+Option+I |
| Track Header Controls… | unassigned |
| Split at Playhead | Command+K |
| Clip Settings… | unassigned. Assign it in **Keyboard Shortcuts…**. |
| Align Clip Start to Playhead | unassigned |

### Channels, markers and magnification

| Command | Shortcut |
| --- | --- |
| Select All Channels | Control+Shift+B |
| Toggle Left Channel | Control+Shift+L |
| Toggle Right Channel | Control+Shift+R |
| Add Marker at Playhead | M or Control+Q |
| Markers… | unassigned |
| Go to Previous Marker | unassigned |
| Go to Next Marker | unassigned |
| Rename Last Marker… | unassigned |
| Audition Around Marker | unassigned |
| Select Between Markers… | unassigned |
| Selection Ends… | unassigned |
| Save Named Range… | unassigned |
| Named Ranges… | unassigned |
| Add or Move Marker… | Control+Shift+Q |
| Add Marker at Selection Start | Q |
| Add Marker at Selection Finish | Shift+Q |
| Select Next Marker Interval | Control+H |
| Move Start to Next Marker | Control+J |
| Move Start to Previous Marker | Control+Shift+J |
| Move Finish to Next Marker | Option+J |
| Move Finish to Previous Marker | Shift+Option+J |
| Show Spectrogram | unassigned |
| Inspect Spectrogram… | unassigned |
| Spectrogram Channel… | unassigned |
| Increase / Decrease / Reset Spectrogram Height | unassigned |
| Set Spectral Selection… | unassigned |
| Clear Spectral Selection | unassigned |
| Attenuate Spectral Selection… | unassigned |
| Zoom In | Up or Shift+Up |
| Zoom Out | Down or Shift+Down |
| Show Entire File | Shift+A |
| Zoom to Selection | Shift+S |
| Previous Zoom | Shift+P |
| Zoom 10:1 | Shift+0 |
| Zoom 1:1 | Shift+1 |
| Show One Second | Shift+2 |
| Show Ten Seconds | Shift+3 |
| Show One Minute | Shift+4 |
| Show One Hour | Shift+5 |
| Specify Zoom… | Shift+Y |
| Recall Custom Zoom | Shift+U |
| Increase Amplitude Scale | Control+Up |
| Decrease Amplitude Scale | Control+Down |
| Reset Amplitude Scale | Shift+V |

## Factory effect preset index

Open an effect and choose a name from **Presets**. The preset sets the controls and any points on the curve. Check the values, then listen to the preview before you apply it. Some names give a value, such as “−3dB” or “1kHz notch”. For a preset named “Alien”, play it to hear what it does. You can use your own presets from the same menu.

![Peak Normalise with its Presets menu, peak target and independent channel option.](images/peak-normalise.png)


### Effects A to F

**Auto Gain** — Adjust to 50% · Clip reducer · Default · Fast gain update · High gain · Maximize voice with high noise · Medium attack, lower peak · Medium gain update · Peak reducer · Slow gain update.

**Bandpass** — Band slide up · Default · Narrow to wide · Telephone · Voice hum and hiss filter · Wide to narrow.

**Bandstop** — Notch slide down · Reduce vocals · Remove 50Hz · Remove 60Hz.

**Censor Tone** — Beep · Default · Gibberish · Low tone · Mute · Overwrite with clipboard · Quiet buzz · Siren · Static overlay · Straight clipboard mix.

**Change Volume** — -3dB · 150% · 75% · Default · Double · Double amplitude · Half · Half amplitude.

**Channel Mixer** — All left · All right · Blend channels · Cancel vocals · Default · Double vocals · Exchange channels · Inside out · Invert · Mid/side to stereo · Mono left · Mono mix · Mono right · Passthrough.

**Compressor/Expander** — 2:1, hard · 2:1, soft · Boost loud parts · Boost quiet parts · Default · Hard limit at -6dB · Noise gate · Noise gate 2 · Noise gate 3 · Reduce loud parts · Reduce peaks · Reduce quiet parts.

**Doppler** — Approach and recede · Default · Faster · Slow down · Slower · Speed up · Spin the record · Vibrato.

**Dynamics** — Absolute value · Amplify light · Amplify low volume · Blare · Clip · Coarse quantize · Cut center amplitude 25% · Default · Hiss noise · Invert · Mid-level scratch and crackle · Negative clip · Sign change · Soft clip · Soft saturation · Threshold · Weird.

**Echo** — 5 one second echoes · Computer stutter · Default · Heavy robotic · Reverb · Robotic · Robotic feedback · Short stereo echoes · Single repeat · Stereo echoes · Stereo repeats · Stereo reverb · Tunnel reverb.

**Equalizer** — Boost bass · Boost mid · Boost treble · Default · Equal loudness · Inverse RIAA EQ curve · No bass · Only bass · Reduce bass · Reduce mid · Reduce treble · RIAA EQ curve · Thin.

**Fade In** — -12dB to 0dB, logarithmic · -90dB to 0dB, logarithmic · 50% to full volume, linear · Default · Silence to full volume, linear · Silence to full volume, logarithmic.

**Fade Out** — 0dB to -12dB, logarithmic · Default · Full volume to 50%, linear · Full volume to silence, linear · Full volume to silence, logarithmic.

**Flanger** — Alien · Big and small · Chorus · Chorus 2 · Chorus 3 · Classic · Classic 2 · Classic 3 · Default · Delay 100ms · Double voice · Drunk · Fix off-center 45rpm · Gargle · Heavy long echoes · Heavy reverb · Hollow · Invert feedback · Pitch bend · Reverb · Robot · Robot hollow · Scary · Scary in stereo · Shakey · Sick record player · Slow, slight flanger · Stereo echo · Stereo reverb · Through the skull · Tremolo, 50%, 10Hz · Tremolo, full, 5Hz · Vibrato · Warped · Wobble.

**Frequency Blend** — Chipmunk sing-along · Default · Extra bass · Frequency blur · Pitch slide down · Pitch slide up · Sustain pedal.

### Effects H to P

**High-pass Filter** — Fade in bass · Fade out bass · No bass · Rumble filter · Whisper.

**Loudness** — Average online music · Broadcast −23 LUFS · Classical · Default · Electronic dance music · Loud (modern compressed) · Spoken word −16 LUFS · Standard.

**Low-pass Filter** — Default · Fade out treble · Muffled.

**Match Volume** — Classical, -22dB · Default · Modern, -16dB · Typical, -18dB.

**Mechanize** — Clipboard · Default · Helicopter · Intermittent · Star Wars droid high · Star Wars droid low · Untuned radio.

**Multiband Compressor** — 2:1 at -30dB, hard knee · 2:1 at -30dB, soft knee · Breath filter · De-esser, wide reduction · Default · High end 10000Hz gate · High end 6000Hz limiter · Low end 200Hz gate · Low end 200Hz limiter · Raise quiet vocals · Sibilance reduction.

**Multichannel Mixer** — 7.1 front to back · Default · Mono left to multichannel · Multichannel to stereo, 100% · Multichannel to stereo, 25% · Multichannel to stereo, 50% · Stereo to multichannel · Swap channels.

**Noise Gate** — Default · High noise · Ignore mouse clicks · No ignoring of brief sounds · Slow attack and release.

**Noise Reduction** — Average at 75% · Changing background · Clipboard noise print · Default · Frequency peak limiter, -60dB · Gentle clipboard reduction · Hiss removal · Initial noise · Light hiss removal · Noise floor at -70dB · Noise floor at -80dB · Output initial noise · Reduce hum · Shaped hiss reduction · Very light hiss/rumble removal.

**Offset** — Default · Shift down · Shift up.

**Parametric EQ** — 10 band · 1kHz notch · 5 band · Bass boost · Default · Equal loudness · Treble boost.

**Peak Normalise** — 90% · Default · Full dynamic range · Full scale · Half dynamic range · Leave 1 dB headroom.

**Pitch** — 75%, tempo unchanged · C to B · C to C# · C to D · Default · Down one octave · Up one octave.

**Pop/Click** — Aggressive · Default · Excessive · Passive.

### Effects R to V

**Reduce Centre** — Default · Full stereo · Instrumental mono · Instrumental stereo · Reduced vocals with extra stereo · Reduced vocals with more stereo · Reduced vocals with some stereo · Simple bandstop · Simple cancellation.

**Remove DC Offset** — Default · Remove stable offset · Remove varying offset.

**Reverb** — Concert hall · Default · Long hall · Room · Small room.

**Shape Volume** — ADSR Envelope · Attack and fade · Centre dip · Default · Duck (drop out) · Exp fade in · Exp fade out · Fade for voice-over · Fade in · Fade out · Faded ends · Power failure · Sharp faded ends.

**Silence Reduction** — Default · Eliminate all silences · Reduce silences 50% · Reduce silences to half a second · Shorten silences longer than 5 seconds.

**Smoother** — Default · Dull · Reduce hiss.

**Spectrum Filter** — 5dB gain range · Bandpass 1000Hz to 2000Hz · Bandpass 150Hz to 10000Hz · Bandpass, 1000Hz to 2000Hz, @192kHz · Bandstop 1000Hz to 2000Hz · Boost bass · Boost bass (magnified) · Boost mid range · Boost mid range (magnified) · Boost treble · Boost treble (magnified) · Cut high frequencies · Default · Highpass 1000Hz · Inverse RIAA curve · Lowpass 1000Hz · Notch at 1000Hz, 50Hz wide · RIAA equalization curve · Rumble filter (heavy) · Rumble filter (light).

**Stereo Center** — Boost center · Boost sides · Boost vocals · Default · Instrumental · Left side only · Reduce music · Reduce sides · Reduce vocals · Remove center channel · Remove side channels · Remove vocals · Right side only · Sides only · Vocals.

**Stereo Pan** — All left · All right · Default · Go to left · Go to right · Half left · Half right · Left to right · Right to left · Slightly right, volume change only · Warper.

**Time** — 150% similarity · 200% via FFT · 200% via rate · 200% via similarity · 50% via FFT synth · 50% via rate · 50% via similarity · 60% via FFT · 80% via similarity · Deep voice · Default · Make it 30 seconds long, if possible · Vinyl 45 to 33 1/3.

**Voice Over** — Default · Fade background to silence · Fast fading · Half second fade · Loud background · Slow fading.

## Support AUdit

[Ashley Cox](https://ashleycox.co.uk) develops AUdit.

Choose **Help → Donate to AUdit** to open PayPal in your browser. This works with no document open.

To add a key, open **AUdit → Keyboard Shortcuts…** and search for **Donate to AUdit**. Select the row and click **Add Shortcut…**. [Use VoiceOver and customise shortcuts](#use-voiceover-and-customise-shortcuts)

![The Donate to AUdit command selected in Keyboard Shortcuts.](images/donate-shortcut.png)

If you like AUdit and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. AUdit is and always will be free.
