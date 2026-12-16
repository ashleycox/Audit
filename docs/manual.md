# AUdit manual

## Start here

Choose **Open…** in the [New Document window](#open-a-sound-or-a-project) or **File → Open…** and select an audio file. Time runs from left to right across the waveform. By default, each channel has its own lane. Click where you want to start, then click **Play** or press **Space**.

![A stereo recording with a marked passage. The transport, selection times and meters sit below the waveform.](images/editor-overview.png)

Drag across a passage to select it, or press **[** and **]** as you listen to mark its start and finish. Drag either bracket to adjust the selection. Check the start time, finish time and length below the controls. Click **Play Selection** to hear just that passage.

To check a cut, use **Selection Ends…** to inspect both boundaries at once. Choose **Compare Edit…** to hear the original passage and the proposed join. You can [review several cuts together](#review-an-interview-from-the-keyboard) before changing the sound.

To arrange several recordings, choose **File → New → New Project** or add a track to the open sound. Drag a clip by its name to move it along the timeline. Use **Clip Settings…** for precise positioning, trims and fades. The track headers let you mute or solo tracks, arm them for recording and change their settings.

Save a project to keep the tracks and clips editable. Export a mix when you need a single audio file. See [Edit clips and mix a project](#edit-clips-and-mix-a-project) and [Save and export](#save-and-export).

![Two tracks in a project. The clip blocks show where the keys and bass play together and where each track has gaps.](images/timeline.png)

Open this guide from **Help → AUdit Help** or press **F1**. Search for the task or use **Contents**. In Help Viewer, click **View full size** to read small labels in a screenshot. Click **Back** to return to the steps.

The examples use AUdit’s **Default** shortcuts. To look up or change a key, open **AUdit → Keyboard Shortcuts…**. With VoiceOver, navigate this guide by heading or link. Interact with a table to read it by row or column.

### Choose a task

- [Open a sound or a project](#open-a-sound-or-a-project) · [Navigate the waveform](#navigate-the-waveform) · [Mark a selection](#mark-recall-and-measure-a-selection)
- [Trim a passage by ear](#trim-a-passage-by-ear) · [Review several edits](#review-edits-by-ear) · [Edit clips and mix a project](#edit-clips-and-mix-a-project) · [Apply and compare effects](#apply-and-compare-effects)
- [Record a mic or Mac audio](#record-hardware-or-mac-audio) · [Start a Quick Recording](#start-a-quick-recording) · [Set up a multitrack recording](#set-up-a-multitrack-recording)
- [Chain effects and plug-ins](#chain-built-in-effects-and-plug-ins) · [Find speech, sounds and level changes](#find-hear-and-edit-passages-with-audio-analysis) · [Correct or export captions](#correct-translate-and-export-timed-captions)
- [Measure speed, wow and flutter](#set-playback-speed-and-measure-wow-and-flutter) · [Save your work](#save-and-export) · [Export one or more formats](#export-one-or-more-formats) · [Process a folder of recordings](#process-a-folder-of-recordings)
- [Find commands and customise shortcuts](#find-commands-and-customise-shortcuts) · [Check the edit status and use VoiceOver](#check-the-edit-status-and-use-voiceover) · [Look up a setting](#settings-reference) · [Find a default shortcut](#default-keyboard-shortcuts) · [Check for updates](#check-for-updates)

### What the editor measures

The **playhead** shows the current playback position. The **brackets** mark the selection you want to edit. The **view** is the part of the recording visible at the current zoom level. Use a **marker** to save a position you’ll want to return to.

A **sample frame** contains one sample per channel at the same instant. At 48,000 Hz, a selection from frame 48,000 to frame 96,000 starts one second into the file and lasts one second. It includes frame 48,000 and ends just before frame 96,000. To insert audio at a single point, set both brackets to the same frame.

In a project, click **Selection Details** beside the selection times to check which tracks, channels and time range the edit will use. **Tools → Read Aloud → Read Edit Target** reads all three. Each clip plays a slice of a source file, and clips can overlap. Arm a track to record to it. Use **Monitor** to hear a hardware input or **Solo** to hear one track on its own.

**dBFS** measures signal level relative to digital full scale. A peak close to 0 dBFS leaves little headroom. **RMS** gives the effective signal level over an interval. **LUFS** measures loudness, taking the ear’s sensitivity to different frequencies into account.

**Gain** changes the level by the number of decibels you specify. A gain of 0 dB leaves the level unchanged. Adjust playback volume to change what you hear in your speakers or headphones. Adjust track or master gain to change the exported mix.

### Find a feature by menu

- **AUdit** has **About AUdit**, **Settings…** and **Keyboard Shortcuts…**. About shows the version and links to the developer’s site. Direct downloads with updates enabled also have [update commands](#check-for-updates). **Services** shows the macOS services for your selection. **Hide AUdit**, **Hide Others** and **Show All** change which apps you can see. **Quit AUdit** finishes project recording and dictation and asks about unsaved work.
- Use **File** to create, open, save, import, export or share audio. Use **Edit** for the clipboard, selection, channels and undo history.
- **View** has the inspector, mixer, markers, zoom and display options. **Transport** has playback, recording, navigation and listening controls.
- **Tracks** has track, clip, folder and automation commands. **Effects** has processors and effect chains.
- Use **Analysis** to measure levels, find sounds, transcribe speech or work on repairs. Choose **Tools** for generators, file comparisons, batch processing and other utilities.
- Use **Window** to arrange documents or switch windows. **Help** opens the guide and includes **Donate to AUdit**. [Support AUdit](#support-audit)

If a command is dimmed, press **Command+Shift+P**, search for it and select it to read the explanation. For example, **Tools → Generate → Tone…** needs a waveform. **Apply Plug-ins to Selection…** needs a selection the plug-in can process. **Record New Take** needs an unlocked, armed track with an input.

Cut, Copy, Paste, Select All, Undo and Redo work on text while a text field has focus. Click the waveform or a track lane to get back to editing sound. Open **Edit → Undo History…** to see the edits in the document. [Browse and restore edit history](#browse-and-restore-edit-history)

### Check for updates

Choose **AUdit → Check for Updates…**. If an update is available, AUdit asks before installing it. If the app needs to restart, you can save your work before it quits.

To check in the background, turn on **AUdit → Automatically Check for Updates**. Automatic checks are off by default. To assign a shortcut to either command, search for “updates” in **AUdit → Keyboard Shortcuts…**.

![Searching for updates in Keyboard Shortcuts shows Automatically Check for Updates and Check for Updates.](images/update-commands.png)

These commands appear in direct downloads and source builds that have updates enabled. For a Mac App Store copy, check for updates in the App Store.

## Open a sound or a project

When you start AUdit without opening a file, the **New Document** window offers two choices.

- **New Sound** (**Command+N**) opens an empty waveform. The button shows the channel count and sample rate.
- **New Project** (**Command+Shift+N**) opens the multitrack timeline. The button shows the sample rate and the name of your [starting template](#start-with-a-sound-or-project-template), if you chose one.

![New Document offers a mono waveform at 44,100 Hz or a multitrack project at 48,000 Hz. Open and Cancel are below.](images/new-document.png)

With VoiceOver, move to a button to hear its format and press **VO+Space** to choose it. Press **Escape** or choose **Cancel** to leave AUdit open without creating a document. You can still choose **File → New → New Sound** or **File → New → New Project**. Adding a track to an open sound also starts a project.

To use an existing file, choose **Open…** (**Command+O**) in the window or the **File** menu. A recording opens in the waveform editor with the whole sound selected. A project opens on the timeline with its tracks and clips in place. To skip the New Document window, change **When opening AUdit without a document** in **Settings → General**.

An empty sound shows its channel count and sample rate. Choose **Record…** to select an input, then **Start Recording**. Choose **Open…** to open a file. **Paste** appears when you have audio on the clipboard.

To work with tracks in the same window, choose **Add Track → Mono Track** or **Stereo Track**. AUdit keeps the sound’s sample rate. With a sound already open, use **Tracks → Mono Track** or **Tracks → Stereo Track**. The original audio becomes the first track. Undo the change to return to the waveform. Cancelling the first import or closing **Track Settings…** without making a change also returns you to the waveform.

In an empty project, choose **Record…** or press **F9** to [record the first track](#record-the-first-track). To use existing recordings, drop them onto the timeline or choose **Import Audio…**. **Add Mono Track** and **Add Stereo Track** move keyboard focus to the new track. Where a command has a shortcut, the button shows the key in your current layout.

![An empty sound with Record, Open and the Add Track menu.](images/empty-sound.png)

![An empty project with Import Audio, Record, Add Mono Track and Add Stereo Track.](images/empty-project.png)

![The open audit-demo.wav file in a waveform window. Both channels share the ruler at the top.](images/waveform.png)

To close several documents, finish any recording or processing, then choose **File → Close All Documents**. AUdit asks about each unsaved document. Cancelling leaves that document and the remaining ones open.

### Make room for your work

To group windows in tabs, choose **Window → Merge All Windows**. Use **Move Tab to New Window** to pull one tab out. Choose **Float Editor Window** to keep an editor above the other windows. **Transport → Control Window** opens a small set of controls for the active sound. Use **Settings → Appearance** to put the waveform transport below or beside the editor, or to hide it.

Press **Option+F7** to move from the editor to the transport, the analysis results and the inspector. **Shift+Option+F7** goes the other way. AUdit skips hidden areas. Use Tab to move between controls in an area and **Shift+Option+F6** to return to the control where you started. The three commands are in **Window**. A sheet has its own tab order. When you close it, focus returns to the control you used to open it. If the edit removed that control, focus returns to the audio.

A blue and white outline marks the control you moved to. It disappears as you continue editing.

![The Play or Pause button outlined after moving keyboard focus to the transport.](images/focus-transport.png)

In a small project window, press **Shift+Option+F7** from a track lane to focus the open inspector. Press **Shift+Option+F6** to return to the lane.

![The overview, selected track and analysis strip in a small project window. Keyboard focus is on the Inspector button for the Voice track.](images/timeline-inspector-focus.png)

If a search leaves the markers, named ranges or audio clipboards list empty, choose **Clear Search**. In **Clips & Markers**, **Clear Filters** also resets **Show** to include both clips and markers. The Analysis pane distinguishes a filter with no matches from a cancelled or failed analysis. If audio files are missing, relink them before running the analysis again.

![Clear Filters in the Clips and Markers browser after a search with no matches.](images/empty-filtered-clips.png)

In the **Window** menu, **Cascade Document Windows** stacks windows so you can reach each title bar. **Tile Document Windows Horizontally** stacks the editors top to bottom. **Tile Document Windows Vertically** puts them side by side. AUdit tiles the visible editors on each screen in the current Space, keeping tabs together and floating windows above the other editors. If the smallest window sizes still won’t fit in rows or columns, AUdit cascades them.

A detached tool, such as Undo History or the Mixer, shows its document’s name in the title bar. If two files share a name, AUdit adds a folder name or a number. From a tool, press **Option+F8** or choose **Window → Return to Document** to go back to its editor.

Choose **Window → Bring Related Windows Forward** to bring the editor and its tools to the front, including any you’ve minimised. To gather them on one display, use **Window → Arrange Related Windows on This Screen** from a window on that display. AUdit puts the windows side by side or cascades them if they won’t fit. Full-screen windows stay put. When you disconnect a display, AUdit brings any stranded tools back into view.

![Undo History for audit-demo.wav. The folder name Reading distinguishes this sound from another file of the same name.](images/related-document.png)

In **Settings → Appearance**, turn on **Automatically tile document windows when a document opens or closes** to tile those windows from top to bottom. The setting starts off. With it on, one remaining editor fills the space. Full-screen and minimised windows stay put.

## Trim a passage by ear

### Try a cut on an example sound

1. Choose **AUdit → Open Keyboard Practice Sound**. Drag across the fourth note, from 3 to 4 seconds. Drag either bracket to adjust it, or choose **Edit → Selection → Set Selection…** and enter the times in **Seconds**.
2. Click **Preview Cut** beside **Play Selection**. You can also choose **Transport → Preview Cut** or press **Option+P**. Listen for the join. If it sounds abrupt, move a bracket and try the preview again.

   ![The brackets surround Note 4. The scissors beside Play Selection preview the cut.](images/trim-cut.png)

3. Choose **Edit → Delete Selection** or press **Backspace**. Play across the join to check it. To keep the original, save the edited version under a new name with **File → Save As…**. To restore the deleted passage, press **Command+Z**.

Use **Compare Edit…** to switch between the two versions or hear whether a short crossfade smooths the join. [Mark, recall and measure a selection](#mark-recall-and-measure-a-selection)

### Find both boundaries while listening

Press **Space** to start playback and again to pause. By default, **Left Arrow** and **Right Arrow** move by a tenth of the visible time span. If you can see ten seconds, one press moves one second. Press **Up Arrow** to zoom in for a smaller step or **Down Arrow** to zoom out.

If you go past the start, pause and hold **J** or **F5** to hear the audio wind back. Let go at the right spot, then press **[** or **I** to mark **Start**. Play to the end of the passage and press **]** or **O**. To wind forward while paused, hold **L** or **F6**. For half speed, hold **K** and press **J** or **L**. Let go of either key to pause.

Under **Settings → Playback → Rewind and fast-forward when paused**, choose how to wind. **Hold to wind** is the default. A menu or accessibility button in this mode plays one zoom step, then pauses. **Jump one step silently** uses your seek distance and stays paused. **Keep winding** starts on one press. Use Space to stop winding. During normal playback, J and L start continuous winding. Set a speed for each direction in **Transport**.

You can set either bracket during playback. AUdit uses the frame you hear when you press the key. During a waveform preview, changing speed or switching edit channels preserves the end point and the current loop count. You can set separate spoken announcements for playback and winding.

Use **Option+[** or **Option+]** to hear up to a second before or after the playhead without moving the brackets. **Control+[** plays the selection.

Press **Backspace** or **Forward Delete** to remove the selection. Use **Command+X** to put the removed audio on the clipboard as well. If you cut the sound you’re hearing, ordinary playback continues from the join when there’s audio left to play. If playback is already paused or stopped, it stays that way. **Command+Z** restores both the audio and the selection. To leave silence in place of the passage, turn off **Close gaps automatically** before editing.

## Review edits by ear

Stage cuts and gain changes as you listen, then play the joins in sequence. You can adjust or bypass each proposal before applying the group. Start with a waveform or project. You don’t need to run an analysis first.

### Review an interview from the keyboard

1. Open the interview or use **AUdit → Open Keyboard Practice Sound**. For a project, select the microphone tracks you want to edit together.
2. Press and release **K** to play. Mark a pause with **[** and **]** and press **Shift+X** to propose a cut. Mark a second pause and press **Shift+X** again. If you’re practising with the melody, mark two separate notes instead.
3. Press **Shift+B** to open **Review Staged Edits**. Press **J** to hear the joins. In the editor, **J** still rewinds.
4. Press **P** to return to the first cut. Compare the original (**O**), the proposed edit (**E**) and the audio you would remove (**R**). Press **B** to bypass this cut and move to the second.
5. Hold **2** briefly to move the start of the second cut later. Release the key to hear the new join. Press **0** to restore the original boundaries.

If you’re typing in a field, press Tab to leave it before using a letter or number as a shortcut. For a mono or stereo waveform with all channels selected, choose **Keep Editable** to move the review into a project. Choose **Apply Included Edits** when you’re ready, then save the document. See [Collect and compare edits](#collect-and-compare-edits) for the remaining controls or go to the [shortcut table](#shortcuts-for-reviewing-edits).

![The Default layout in Keyboard Shortcuts, filtered to show commands for Review Staged Edits.](images/review-keys.png)

### Collect and compare edits

1. In a waveform, select the channels to edit. In a project, select and unlock the microphone tracks that should move together. Leave music unselected to keep it in place. Play the recording and press **[** and **]** to mark a passage.
2. Press **Shift+X** to stage a cut or **Shift+G** to stage a gain change (initially −5 dB). Repeat as you listen. For all named ranges, use **Shift+D** for cuts or **Shift+F** for gain changes. These commands are also in **Analysis → Staged Edits**.
3. Press **Shift+B** or choose **Review Staged Edits…** in the same submenu. Each row identifies the edit, affected and omitted tracks or channels, times, frame numbers and whether it’s included. Use **Previous** (**P**) and **Next** (**N**) to focus on one edit. **Accept and Next** (**A**) includes it. **Bypass and Next** (**B**) leaves it out. To change the decision without advancing, press **I**. These choices leave the source unchanged.
4. Set **Audition Scope** (**S**) to **Selected Edit** or **All Included Edits**. Moving with **Previous** or **Next** switches to **Selected Edit**. Press **J** for **Play Joins** to hear up to half a second on either side of each change, skipping the material between edits.
5. Use **Start −1**, **Start +1**, **End −1** or **End +1** to adjust a cut or gain change by one sample frame. Hold **1**, **2**, **3** or **4** respectively to repeat. Release to hear the join. The spoken adjustment follows playback. **Reset Bounds** (**0**) restores the original boundaries. To change gain, enter −96 to +24 in **Gain (dB)** and choose **Set Gain**. Check the audition scope first. It determines whether the change affects one gain edit or every included gain edit.
6. Resolve any overlaps, then choose **Apply Included Edits**. **Undo** reverses the whole batch. Cutting across every track also moves project markers and named ranges. Cutting on a subset leaves the project clock in place. A gain adjustment splits intersecting clips and retains their audio and fades.

#### Compare the proposed edits

The heading shows how many decisions you’ve included, the proposed length and the change in frames. **Source** gives the frames in the recording. **Join at** gives the position of a cut after earlier cuts. **Result** shows where a passage will play. **Same time** means it stays at its source position. If earlier cuts move two microphones by different amounts, check each track’s time. **Play Joins** visits both positions.

**Review needed** means the list includes an overlap or a decision made on different audio. Select an overlapping row and change its bounds, exclude it or choose **Remove Selected Edit**. The totals update when the group can be applied.

- **Play Original** (**O**) and **Play Proposed** (**E**) let you compare the passage before and after the change. **Play Removed** (**R**) isolates the cut audio or the difference made by a treatment that preserves length. In a project you hear the chosen tracks through their buses at the original positions, without unrelated sources or clips on the returns.

- **Cycle Comparison** (**C**) steps through the original, proposed and removed audio. **Play Programme** (**G**) plays the entire proposed mix and reports its length. Press **T** to stop.

![Linked interview review with two microphones, an unchanged music bed, a bypassed pause and the gain and audition controls.](images/review-linked.png)

**Keep a waveform editable.** For a mono or stereo waveform, choose **Keep Editable** before applying the edits. AUdit puts the source on a single project track in the same document. Cuts and gain changes must include every channel. The brackets and review decisions carry over. Save the project to keep the arrangement.

![Reviewing a marked passage before choosing Keep Editable.](images/review-waveform.png)

Use **Roll −1** or **Roll +1** to shift both boundaries by one frame without changing duration. On a project cut, enter **Crossfade frames**. Use 0 for a straight cut or at least 2 frames for a blend. Leave enough source audio on both sides on each linked track. Choose **Play Joins** to check the result.

![Reviewing a cut on one project track with the roll controls and crossfade length.](images/review-join.png)

**Revisit individual decisions.** In a project, choose **Reopen Applied Edits** (**U**) to bring consecutive batches back into one list. AUdit restores the audio on either side of the edits and adjusts later positions for earlier cuts on each microphone. Change or bypass a row and apply the list again. **Undo** restores the previous arrangement. If a later edit crosses an earlier join, uses differently timed tracks or overlaps another treatment, restore the corresponding saved version instead.

![A completed review with Reopen Applied Edits and a return point under Saved Version.](images/review-reopen.png)

#### Keep review decisions between sessions

Save the project to retain pending edits, their inclusion states and the selected row. Enter a **Version name** and choose **Save Version** to mark a point you can return to. Applying a group also saves its original arrangement.

To go back, choose a **Saved Version** and click **Restore Version**. AUdit restores the entire arrangement and decision list and saves a copy of the mix you left. If you make an unrelated project edit, AUdit saves the pending review with its original arrangement to prevent it from affecting the wrong audio.

Versions can retain recordings you’ve cut from the mix. Audio exports include only applied changes. For a waveform, turn on [Remember waveform sessions](#resume-a-waveform-session) to keep pending decisions on this Mac.

Saving a waveform writes the audio as you last edited it. To include a proposal in the file, apply it before saving. If you change the source, the row reads **Stale**. Undo the change to work on the original, or select the row and choose **Use Current Audio**. AUdit checks the same frame numbers and channels in the current sound. The edit stays excluded. Compare **Play Original** with **Play Proposed**, then turn on **Include Selected Edit** if the change still fits. If the frames or channels no longer exist, remove the row and mark the passage again.

![A stale waveform decision with Use Current Audio available and Apply Included Edits disabled.](images/stale-staged-edits.png)

**Keep the last 50 project edits** starts off for each project. Turn it on in **Review Staged Edits…** to save the arrangement before ordinary edits such as setting a level or removing a track. Save the project. On reopening, choose the numbered **Before** entry under **Saved Version** and use **Restore Version**. This works even if the last edit removed all tracks. Versions include the timecode settings. Save private analysis separately or use **Store Analysis in Project**.

Automatic versions share their source recordings. After 50 automatic versions, the oldest automatic one makes room for the next. Named versions and the sources of applied reviews stay available. Undoing an import preserves any take you explicitly saved with **Save Version**. Turning history off stops new automatic versions and keeps existing ones. To leave history out of a shared copy, clear **Include edit list and saved versions** in **File → Share → Share Project Archive…**.

### Review clicks and clipped peaks

1. Select the waveform channels or unlocked project tracks. Mark a range, or clear the brackets to scan the whole source. Choose **Analysis → Findings → Repair Centre…**.
2. Leave **Clicks** and **Clipped peaks** checked, or choose one. For clicks, set the impulse threshold in **dBFS** from −100 to −3 (default −24) and **Tolerance %** from 100 to 10,000 (default 500). Raise either value to ignore more transients. Choose **Find Repairs**. A second scan adds only new candidates.
3. The centre shares the staged edit list. Each new candidate starts bypassed. Use **Selected Edit** and **Play Original**, **Play Proposed** and **Play Removed** to check the result. **Accept and Next** includes the edit. **Bypass and Next** leaves the original sound in place. **Previous** revisits a decision.
4. Check all included rows, including any proposals staged before the scan. Choose **Apply Included Edits** to apply the group to the current document. For a mono or stereo waveform, you can choose **Keep Editable** first to move the review into a project. Check headroom after reconstructing clipped peaks. **Undo** reverses the group.

AUdit scans original samples before track processing. It interpolates isolated impulses between neighbours and estimates short clipped peaks from the slopes on either side. It skips overlapping project clips and passages without enough surrounding audio. Sharp musical transients can look like clicks. For longer or uncertain damage, check Recording Quality, room tone and spectral repair.

![Repair Centre with two proposed clicks, the first selected for comparison and both bypassed.](images/repair-centre.png)

### Stage edits from findings

Open **Analysis → Staged Edits** or the finding’s **Edit Range → Staged Edits** menu. Choose **Stage Cut**, **Stage Room Tone Replacement** or **Stage Clipping Repair**. A staged cut closes the gap on its source. In a project, the finding must use one editable track and all its channels. A staged clipping repair needs the same source as **Repair Clipping…**.

To replace a sound with room tone, play a room-tone finding. Choose **Use Finding as Room Tone**. Select the finding you want to replace on the same track and channels. Choose **Stage Room Tone Replacement**. AUdit repeats the room tone if needed and keeps the span the same length. In a project, each span must fit a compatible clip. The chosen audio must be clear of overlaps and fades, and the clips must have no gain change.

1. Open **Review Staged Edits…** from the menu or the Analysis window. Select a row to check its target, range and timing change.
2. Set **Include Selected Edit** to keep the row in the batch or leave it out. To drop it from the list, choose **Remove Selected Edit**. If two included edits overlap on the same target, leave one out or remove it. If the audio changed, remove old rows and stage edits from the current sound.
3. In **Audition Scope**, choose **Selected Edit** or **All Included Edits**. Use **Play Original** and **Play Proposed** to hear the change. In a project, you hear the mix. Use **Stop** to end the audition.
4. Choose **Apply Included Edits** when ready. You can undo the whole group in one step. **Applied from This Review** lists the edits you have made in this session.

## Browse and restore edit history

Choose **Edit → Undo History…**. The **Edits** list shows the most recent change first. **Starting State** is the document before the first edit. **Current** identifies the version in the editor. **Saved** identifies the last saved version if it’s still in the list. Select an **Undo** row to go back or a **Redo** row to go forward.

![Undo History with a version selected and the playback and Restore Version controls under the waveform.](images/history.png)

1. Type part of a name into **Search Edits** to narrow the list. Click a row or use the arrow keys when the list has focus. With VoiceOver, interact with the list to read the rows and their status. **Show Current** clears the search and picks the version in the editor.
2. Compare **Selected Version** and **Current Version**. Both show the same time scale, the brackets, the preview range and a moving playhead. A stereo waveform shows two lanes, and a waveform with three or more channels shows them in one lane. A project can show up to eight lanes, with track names when there’s room. Larger projects share the lanes. A filled clip plays in the mix, an outline marks an inactive clip and a dashed line means the source file is missing.

The summary under the two views describes the change from the current version to the selected one. Compare lengths, channel or track counts, markers and other differences here. When the sample rates match, a change in length also appears in frames.

   With VoiceOver, move from the version’s duration to its overview to read the channel or track count, playhead and any partial selection. When each track has its own lane, you can also read its name and whether it’s active.
3. Choose **Play Selected** or **Play Current**. Both playheads follow the same clock. Switch versions during playback to compare the same moment. AUdit shows which version you’re hearing and warns if one ends before the end of the preview. Move **Preview Start** earlier if there’s no audio at that point. A preview lasts up to eight seconds in a partial selection or from the playhead. Near the end it starts a little earlier. Each project preview uses that version’s tracks, mix and inserts. Preview pauses the editor. Choose **Stop Preview** or go to another window to stop.
4. To try an edit separately, choose **Open Copy**. The selected version opens in an unsaved document with its playhead and selection. Save it under a new name if you want to keep it. The original document and its history stay open.
5. Check the number of undo or redo steps beside **Restore Version**. Click it to move to the chosen version. You can redo later steps until you make a new edit. **Edit → Undo** and **Edit → Redo** move one step at a time in the editor or in Undo History when focus is outside the search field. Finish any recording or processing first. If an open project is missing media, locate it before you preview or restore.

By default, Undo History starts afresh when you reopen a document. To keep earlier versions in a project, press **Shift+B** to open **Review Staged Edits**. Use **Save Version** or turn on **Keep the last 50 project edits**, then save the project. See [Review edits by ear](#review-edits-by-ear).

When you have the version you want, return to the editor and choose **File → Save** (**Save Mix** if you’ve added tracks to an existing sound file). To keep a separate copy, use **Save As…** in a waveform, **Save Mix or Project As…** after adding tracks, or **Save Project As…** in a project. Saving to an audio file writes the mix. Save as a project to keep the tracks and mark that version **Saved**.

Search for **Undo History** in **Keyboard Shortcuts…** to bind its menu item and controls. **Search Edits — Focus** takes you to the search box. **Edits — Focus** returns to the list. You can assign keys to focus or change the **Preview Start** slider.

### Resume a waveform session

Turn on **AUdit → Settings… → Files → Storage → Remember waveform sessions**. Open a sound, mark a passage, zoom in and stage a cut. Close the window and reopen the same file. AUdit restores the playhead, brackets, zoom and channel selection. Press **Shift+B** to check your proposals, including any you bypassed. The selected row stays selected.

![Storage and Recovery settings with Remember waveform sessions and Manage Saved Sessions above the folder choices.](images/waveform-sessions.png)

Save any audio changes you want to keep before closing. The session belongs to the saved file. Choosing to discard changes leaves those edits out of the session. An untitled sound needs a filename first. Opening a moved, renamed or externally replaced file starts a fresh session. Crash recovery is separate.

Use **Edit → Undo** and **Edit → Redo** as usual after reopening. An edit that passes between a waveform and a layered project needs the project to preserve its arrangement. Save those versions in the project.

A session can include audio you cut out. AUdit keeps this material in your account on this Mac, outside the audio file. To remove a session, close the waveform and choose **Manage Saved Sessions…** in **Files → Storage**. Check the name, date, size and number of undo steps. A lock marks an open document or the original audio for an effects rack. You can’t select either for removal.

![Saved Sessions on This Mac showing a protected rack original, an open recording and a session available for removal.](images/sessions-review.png)

Select the checkboxes for the sessions you want to remove. With the keyboard, move to a checkbox and press **Space**. Check the count and total size, choose **Move to Trash…**, review the names and confirm **Move to Trash**. AUdit leaves the audio files and project versions in place. Choose **Refresh** if the list has changed. Choose **Done** to close it. Turn off **Remember waveform sessions** to stop saving new sessions.

## Navigate the waveform

Click to move the playhead. Drag to select a passage. To adjust one end of the selection, drag its bracket and check the start, finish and length in the readout.

![Named markers on the ruler and a small view of the whole file below the waveform.](images/waveform-navigation.png)

### Pan, zoom and find your place

Scroll sideways with two fingers to pan the waveform or spectrogram. Pinch to zoom around the pointer. The playhead and brackets stay in place. **Previous Zoom** takes you back to the view before the gesture, even if the view kept moving after you let go.

The box in the overview below the waveform shows the visible part of the file. Drag the box to scroll or drag a handle to change the zoom. Both gestures leave the playhead and selection in place. Click in the overview to move the playhead.

You can also use **View → Zoom → Scroll View Backward**, **Scroll View Forward**, **Zoom In**, **Zoom Out** and **Previous Zoom**. With VoiceOver, use the corresponding actions on the overview.

To extend a selection beyond the view, hold the drag at the edge. Press **Escape** before you let go to put the old selection and view back. Click the selection readout beside the playhead time to type exact bounds. The finish is the first frame outside the selection.

### Use the pointer or keys

Secondary-click the waveform to open a menu of commands for that position and the current selection. Drag with the secondary mouse button to mark a preview range without changing the selection.

To draw the range with the primary button, choose **Edit → Selection → Draw Preview Range**. A dashed line follows the pointer. Release the button to set the range or press **Escape** to cancel. A single click still moves the playhead. Click the dashed rectangle beside the playback buttons to return to selecting audio.

In the spectrogram, dragging with the primary button still selects time and frequency. With classic mouse behaviour enabled, the two mouse buttons set the start and finish brackets.

Use **Edit → Selection** to set the brackets. **Edit → Adjust Selection** moves each bracket in steps or to a zero crossing. **Edit → Trim to Selection** keeps just the marked audio. In **View**, use **Selection** for saved ranges and channels, **Markers** for marks and **Zoom** for the view. Press **M** or **Control+Q** to drop a marker at the playhead.

Use **Shift+[** to move the start earlier or **Shift+Option+[** to move it later. Use those modifiers with **]** for the finish. **Shift+Left/Right** also moves the start. Add **Control** to move the finish. The fine step starts at 0.01 seconds. While paused, a nudge plays a short clip near the moved bracket and keeps the playhead where it is. Set the step in **Settings → Editing → Selection edges**. The four coarse nudge commands have no default keys. Set the arrow seek and skip distances in **Settings → Playback**.

For a fixed jump, use **Transport → Navigate → Seek Backward by Time** or **Seek Forward by Time**. Choose 0.1 second, 1 second, 10 seconds, 1 minute, 10 minutes or 1 hour. The jump leaves the brackets in place at any zoom. A seek inside a playing range keeps its finish and the current pass in a waveform loop. A seek outside it pauses at the new point. Each direction and interval has its own unassigned action in **Keyboard Shortcuts…**.

## File and window commands

### Bring in a sound

- **File → New → New Sound** uses the sample rate and channel count in Settings. **New Project** opens the selected template or an empty timeline. **Tracks → Mono Track** and **Tracks → Stereo Track** add a lane to the open document. With no document open, either track command starts a project with your usual template or empty timeline, then adds the track. If the waveform contains audio, AUdit puts it on the first track.
- **File → Open…** opens sound files and projects. To open a sound from the web, use **Open URL…**. Paste an HTTPS link into **Audio file URL** and click **Open Sound**. Use **Save As…** to keep a copy on your Mac. **Open Recent…** lists your recent files. Select one and click **Open**. **Clear Recent Documents** clears that list.

  ![Open URL dialog with the Audio file URL field and Open Sound button.](images/open-url.png)

- **File → Import → Import and Create…** puts one file into an empty waveform. In a waveform that has audio, or when you choose more than one file, it adds tracks. **Import and Replace…** replaces a sound or the clips on one selected, unlocked track. On a track the new clip starts at frame zero. AUdit marks it as the selection. Use Undo to bring back the old clips. Use **Open…** if each recording needs its own window.

### Save and inspect files

- **Save** writes the active document. Use **Save As…** for a copy of a sound and **Save Project As…** for a copy of a project. After adding tracks to a sound, choose whether to [save the mix or keep the tracks](#save-and-export).

  For a multi-hour recording, allow space for the complete source when you first save a project. Trimming a clip changes which part plays. AUdit can reuse the saved audio on the next save, so the project still contains the parts you trimmed away. To share only the finished programme, export the mix.

- **Save All** saves each changed document and asks where to put new files. Locate any missing project media first. If you cancel or a save fails, AUdit stops the queue. If a drive disconnects or runs out of space, reconnect it or choose another destination, then save again. AUdit checks for cancellation before replacing the previous audio file.

- **Close Window** closes the active window. **Close All Documents** asks about each unsaved document.
- **File Information…** shows the file path, duration, sample rate and counts for frames, channels and markers. It shows the container, codec and sample format if the file has them. Edit title, artist, album artist, album, composer, genre, date, disc and track numbers, copyright and comments. Put one value per line in a tag field. **Comment** takes one value that can span lines. **Choose Artwork…** takes a PNG or JPEG front cover up to 16 MiB. **Remove Artwork** clears it. Choose **Apply Information** to close the sheet and update the document, then **Save**. **Cancel** discards the draft. Undo brings back the old tags and artwork. For a project, the sheet counts tracks, clips and media files. Choose **Done** to return to the editor.

  ![File Information with editable Title, Artist and Album fields.](images/file-information.png)

- **Export Audio…** writes a copy and leaves your document open under its current name. **Save Selection As…** writes a waveform selection. **Export Selected Tracks…** opens export with a file per selected track. To send a stereo mix and keep the tracks, save the project first, then export **Entire project**.

### Check a task or recover from an error

Choose **Window → Activity** to check the current document’s imports, edits, analysis, exports and saves. You can leave this window open while working in another document. Closing it leaves the tasks running.

1. Use **Document** to choose another open document or **All documents and tasks**. **Application tasks** includes plug-in scans and tools opened without a document. In **Show**, choose **All**, **In Progress** or **Needs Attention**. The last includes failures, cancellations and results that need checking.
2. Select a row in **Tasks**. Use the arrow keys to move between rows. The details give the current stage, any item count and the destination when there is one. For a task that saved files, choose a file from **Saved files** and click **Show in Finder**.
3. Click **Cancel Task** when available. **Stopping** means AUdit is waiting for the operation to finish or stop safely. Check the final result. A completed write can finish before the cancellation takes effect. Files already written by a batch remain in the list. **Needs review** after export can mean the file was saved but verification was interrupted.
4. Read the explanation beside the task. Correct the problem in the document or tool, then choose **Retry** if available. Keep the original document and tool open. If the audio has changed, start the operation again from the editor. **Check Remaining** rechecks unfinished batch inputs. In Batch Split, **Retry Failed Files** returns just the failed inputs to setup. It keeps the split settings and leaves the originals in place. **Review Export** returns to the export checks. Use **Choose Destination…**, **Choose Folder…** or the appropriate Save As command to change the destination. Check any replacement request before confirming.

If a drive disconnects during the first import into a sound, the waveform keeps your selection. Reconnect the drive and choose **Retry** before making another edit. You can also retry a cancelled channel split from the original waveform.

If a save fails, keep the document open. Check the destination’s permissions and the space available there and on the scratch disk. If AUdit saved the audio but couldn’t save its editable effects rack, the file appears under **Saved files**. Save again with the window open to keep the rack.

![Activity shows a batch with one saved file, the reason the next file could not be written and a Check Remaining button.](images/activity.png)

**Copy Diagnostic** copies the app version, task type, outcome, counts and any error number. Turn on **Include private names, paths and messages** for the selected row only if you intend to share those details. Review the copied text before sending it.

**Clear Finished** removes the finished tasks in this list. AUdit asks before removing error details, recovery advice or retry options. Running tasks and saved files stay in place. AUdit keeps recent activity in memory until you quit. Automatic recovery saves do not appear here.

### Switch windows

Use **Window → Next Sound Document** to cycle through waveforms or **Switch Between Waveform and Control** to switch to or from the floating transport. **Minimise** sends a window to the Dock. **Zoom** uses macOS window sizing. Pick an open window at the bottom of the menu. [Tabs and tiled windows](#open-a-sound-or-a-project)

## Mark, recall and measure a selection

Drag across the waveform to mark a passage. You can click to move the playhead and keep the brackets where they are.

To enter exact times, click the selection readout or choose **Edit → Selection → Set Selection…**. Enter **Selection start** and **Selection finish**, then click **Apply**. Finish is the first sample outside the selection. It can be the end of the file. Enter the same value twice to mark an insertion point.

Choose **Units** before typing. **Sample frames** counts from zero. **Seconds** accepts fractions, which AUdit rounds to the nearest sample. For **Time**, enter minutes and seconds or hours, minutes and seconds, such as 1:02:03.5. When the document has a programme clock, **Timecode** uses its picture rate and start label. Entering a timecode chooses the first audio sample of that picture frame.

- Begin with + or − to move from the field’s original position. For instance, enter +1 in **Sample frames** to move the finish one frame later. You can also type +1f for a frame or −0.5s for half a second earlier.
- Open **Converted positions** to check the frames, time and, where available, timecode. Switching units keeps the exact frames, even when both ends display the same picture timecode. Finish an incomplete entry before changing units.

To move the playhead without changing the selection, choose **Transport → Navigate → Go to Position…**. Choose the units, enter a position and click **Go**.

![Set Selection marking a single sample from frame 44100 to frame 44101 in a 44,100 Hz project.](images/selection.png)

### Check the start and finish

1. Select a passage, then choose **Edit → Selection → Selection Ends…**. Each panel shows a close-up of one boundary with its time and frame number.
2. Set **Context on Each Side** to 10 ms, 50 ms, 250 ms (the default), 1 second or 3 seconds. Use **Earlier** or **Later** in either panel to move that bracket by the **Fine nudge** step. Percentage steps use the time span of that panel. While paused, you’ll hear a short preview at the new position.

   ![Selection Ends with separate waveforms, times and play buttons for the start and finish.](images/selection-ends.png)

3. Click **Audition Start** or **Audition Finish** to hear that edge on the selected channels or in the project mix. Click **Preview Cut** to hear the cut with the current gap setting. Use **Stop Playback** to stop, then **Close** to go back with your new brackets.

With VoiceOver, read the frame and peak level for each side. You can bind the nudge and play buttons in **Keyboard Shortcuts…**.

### Compare two versions of a passage

1. Choose **Edit → Compare Edit…**. The panel sits beside a wide editor and opens as a sheet in a small window. The two close-ups show the original audio. Check the edit target at the top.
2. Use **Close Gap** to choose how the cut works. It starts with your edit preference. Turn it off to keep the timing and leave silence. With it on, **Use Short Crossfade** works when there is room on both sides of a cut across all waveform channels. It also works at a join that can crossfade on one project track.
3. Click **Play Original** and **Play Proposed** to hear how the join changes. Both play all waveform channels or the full project mix. Switch while you listen to compare the same part of the sound. The panel shows the old and new lengths and how far later audio will move. Check peak, RMS, join and loudness readings where the panel has them.

**Left** and **Right** play the context on either side. **Difference** is available when both versions have the same timing. The panel keeps the two boundaries centred, reports each adjustment in frames and tells you when it has less context at a file edge. Use the arrows under either plot to move that boundary one frame. **Undo Nudge** reverses an adjustment. **Previous Suspect** and **Next Suspect** check other candidate cuts for a jump above the threshold in Transport settings.
4. Click **Stop** to end playback. **Apply Edit** makes the change. **Close** leaves the audio alone and restores the selection you started with. Once you’ve applied a change, **Undo** reverses it in one step.

To assign keys to these controls, search for **Compare Edit** in **Keyboard Shortcuts…**.

### Change a marked range

- **Select All** marks the full sound. **Set Selection Start** and **Set Selection Finish** use the playhead. **Nudge Start Earlier/Later** and **Nudge Finish Earlier/Later** use the fine step. For larger moves use **Nudge Start Earlier by Coarse Step**, **Nudge Start Later by Coarse Step**, **Nudge Finish Earlier by Coarse Step** or **Nudge Finish Later by Coarse Step**. A bracket stops at the edge of the file or the other bracket.
- In a waveform, open **Adjust Selection** in the **Edit** menu or the waveform’s context menu. Choose **Snap Start to Zero Crossing**, **Snap Finish to Zero Crossing** or **Snap Both Brackets to Zero Crossings**. The commands use the reference channel and search radius in **Settings → Editing**. AUdit reports the new position or tells you if it found no crossing. Listen to **Preview Cut** to check the join.
- **Move Start to Beginning** or **Move Finish to End** extends the range to that edge of the file. **Move Start to Finish** or **Move Finish to Start** puts both brackets at the chosen point.
- **Edit → Selection → Select Visible Range** marks the part on screen. **Previous Selection** puts back the last pair of brackets. **Store Selection Range** remembers one range in the open waveform. Use **Recall Selection Range** to get it back after working elsewhere. To keep a point with a supported audio file, use a named marker.
- **Select Channels…** lets you choose which channels to edit or hear. Choices take effect as you make them. At least one stays on. **Select All** restores the full set. Click **Done** to close it. In a supported file you can also use **Select All Channels**, **Left Only**, **Right Only**, **Toggle Left Channel** or **Toggle Right Channel**.
- To keep just a phrase, mark it, check it with **Play Selection**, and choose **Trim to Selection**. **Trim Beginning** cuts what comes before **Start**. **Trim End** cuts what follows **Finish**. **File → Save Selection As…** writes the phrase to a new file and keeps the open sound intact. To trim quiet ends, use the threshold and preview in **Trim Silence…**.
- Under **Edit → Replace**, **Selection with Silence** clears the marked audio and keeps its length. **Selection with Tone…** or **Selection with Noise…** opens a generator set to that length. Use these when other tracks must keep their timing.

### Save and recall named ranges

Mark a passage in a waveform or project. Choose **Edit → Selection → Save Named Range…**, enter a **Range name** and click **Save**. Ranges can overlap. To find one again, open **View → Named Ranges…** and use **Search Named Ranges** with a name, time or frame. Select a row to see its bounds and length.

Use **Sort by** to order the list by **Position**, **Name**, **Duration** or **Reverse order**. **Reveal** fits the chosen passage in the editor without changing the brackets. **Recall Range** sets the brackets. Choosing another row ends an audition.

![Named Ranges with two saved passages and buttons to recall, play or export them.](images/named-ranges.png)

- **Recall Range** moves the brackets and keeps the playhead and edit target. **Audition Range** plays the selected channels or project mix. **Loop Range** repeats until you click **Stop Audition**.
- Use **Rename Range…** to change the name or **Set Range Bounds…** to change the **Range start** and **Range finish** in frames or seconds. Click **Apply** to keep the new bounds. **Delete Range** removes the row. You can undo these changes.
- Choose **Export Range…** for a single range or **Export Named Ranges…** for several. Clear the checkboxes for any ranges you want to omit. Choose the formats and destination folder. AUdit uses the range names for the files. Click **Close** to return to the list.

Save the document to keep its ranges. An audio file stores them in a macOS extended attribute. Use a disk that supports these attributes and keep them when you move the file. Projects store the list inside the project file.

Inserting audio moves later ranges forward and extends any range that spans the insertion. Removing audio moves later ranges back and shortens or removes any ranges within the cut. If you change the length of only some tracks or channels, shared ranges keep their original times. Undo restores the ranges along with the audio.

## Markers and zoom

To mark a point you want to find again, click the waveform and choose **View → Markers → Add Marker at Playhead**. Use **Add Marker at Selection Start** or **Add Marker at Selection Finish** to mark a bracket. While you listen, press **M** or **Control+Q** to drop a marker without pausing. To hear VoiceOver announce new markers, go to **Settings → Accessibility**, choose **Playing** and turn on **Markers added**.

To name a marker, choose **View → Markers → Add or Move Marker…**. Set **Units**, **Position** and **Marker name**, then click **Apply**. If the playhead is on an existing marker, you can rename it or move it to an unoccupied frame. Undo reverses either change.

![Markers sorted by position with Introduction selected and separate audition and reveal controls.](images/marker-list.png)

### Find a marker or select between two

Click a flag or name below the ruler to move the playhead to that marker. Double-click to edit it. The overview shows a tick for each marker.

A number beside a flag, such as **×3**, tells you how many markers share the space. The upper square grip is the selection start, the lower diamond is the finish and the triangle on the ruler is the playhead.

Stop playback and Control-click a group of marks. Choose **Marks Here** and the one you want. From the keyboard, press **Option+M** at the playhead or choose **View → Markers → Cycle Waveform Marks**. Repeat to cycle through nearby marks. In the row above the waveform, pick a mark, type a **Frame** and press Return or choose **Move**. **Earlier** and **Later** move it one frame. **Restore frame** puts it back where it was when you opened the row. **Close** hides the controls.

A bracket stops at its partner. Two markers cannot occupy the same frame. Moving a **Finding highlight** changes the guide on the waveform. Its measurements and reported time stay with the original audio.

![A playhead over both brackets and three markers, with the mark picker and frame field above two rulers.](images/waveform-marks.png)

If the names crowd together, choose **View → Markers → Markers…**. Type a name, time or frame in **Search Markers**. Click a row or press Return to move to the list. Use **Go to Marker**, **Rename or Move Marker…**, **Delete Marker**, **Set Selection Start** or **Set Selection Finish**. Undo restores a deleted mark. With VoiceOver, the rows read out the name, time and frame. Click **Close** or press **Escape** to go back to the waveform.

Use **Sort by** to list markers by **Position**, **Name** or **Reverse order**. **Reveal** centres the waveform on the selected marker where possible. **Audition Around Marker** in this list plays a preview without moving the head or brackets. Choose **Stop Audition** or select another row to stop.

- **Go to Previous Marker** and **Go to Next Marker** move the playhead and keep the brackets. **Rename Last Marker…** names the last mark you dropped. **Audition Around Marker** plays on both sides of the nearest marker or the row selected in the list. **Bracket preview (seconds)** sets the time on each side. At a file edge, you hear as much audio as fits.
- Choose **Edit → Selection → Select Between Markers…**. Pick a **Start marker** and a later **Finish marker**. Each choice shows the name, time and frame. Check **Duration**, then click **Apply**. The playhead, view and channels stay put. Use **Play Selection** to check it by ear or **Zoom to Selection** for a closer look.
- **Select Previous Marker Interval** and **Select Next Marker Interval** move both brackets to the next span in that direction. The start and end of the sound count as edges. Use **Move Start to Previous Marker**, **Move Start to Next Marker**, **Move Finish to Previous Marker** or **Move Finish to Next Marker** to move just one edge. If the start goes past the finish, the finish moves to the end of the file. If the finish moves before the start, the start moves to the beginning.
- Use **Auto Mark…** to find where sound comes back after silence in the selection. Set **Audio threshold (dBFS)** and **Minimum silence between markers (seconds)**, then click **Add Markers**. A lower threshold finds softer sound. A longer gap lets you skip short pauses within a song or sentence. Listen at the marks before you split or export by marker.

### Change what you see

- Use **View → Zoom → Zoom In** or **Zoom Out**. In the editor, **Up** and **Down** do the same thing. **Show Entire File** fits the sound in the window. **Zoom to Selection** or **Zoom to Preview Range** fits the chosen span. **Previous Zoom** goes back one view.
- **Zoom 1:1** shows one sample frame per display pixel. **Zoom 10:1** shows ten pixels per frame. Choose **Show One Second**, **Show Ten Seconds**, **Show One Minute** or **Show One Hour** for a set span.
- Click the duration beside the magnifying glasses or choose **Specify Zoom…**. Type **Visible seconds** or **Frames per pixel**. The other field updates as you type. Check the anchor frame and amplitude scale, then click **Apply**. **Recall Custom Zoom** uses the last duration. A ring on the ruler marks the zoom anchor.
- Use **Zoom to Selection** again to return from a close-up of the same selection. **Previous Zoom** restores the earlier time range and amplitude scale together.

![Specify Zoom with one visible second, eight frames per pixel and the anchor at frame 4,000.](images/specify-zoom.png)
- **Increase Amplitude Scale**, **Decrease Amplitude Scale** and **Reset Amplitude Scale** change the height of the wave. Use them to see quiet samples. The gain stays the same.
- **Scroll View Backward** and **Scroll View Forward** move the view by half its width. **Transport → Navigate → Seek One Page Backward** or **Seek One Page Forward** moves the playhead by the whole view.

### Work at the pointer

In the waveform’s context menu, **Play from Here**, **Set Start Here** and **Set Finish Here** use the pointer position. **Cut**, **Copy**, **Paste**, **Delete Selection**, **Play Selection**, **Preview Cut**, **Peak Normalise**, **Change Volume** and **Noise Reduction** use the current edit target.

Open **Adjust Selection** for fine nudges and zero crossings. **Preview Range** lets you set, hear, zoom to or clear a separate range. To nudge a bracket in a project, open **Adjust Selection** in the track’s context menu. The analysis commands open the pane or act on the selection. Drag with the secondary button to access playback and zoom commands for a range. With classic mouse behaviour enabled, Control-click to open the menu.

### Repair individual samples

Move the playhead to a click and choose **Edit → Sample Editor…**. Choose a **Channel** and the number of frames to show in **View**. The vertical line marks the current frame. Tab to the graph and use Left and Right to move one frame at a time, or Up and Down to change channels. **Previous**, **Next** and the **Frame** field also move the cursor. Frame numbers start at zero.

![Sample Editor showing the sample graph, numeric fields, repair and playback controls.](images/sample-editor.png)

- **Full scale** marks −1, 0 and 1. Triangles mark samples outside that range. Choose **Fit samples** to see the entire peak or enlarge a quiet passage. The dashed trace shows the original and the solid trace shows the repair. Squares mark changed samples.
- Drag to draw, or focus the graph and press **+** or **−** to raise or lower the sample by 1/32768. For an exact value, type it in **Sample** and press Return or choose **Set Value**. A value of 0 is silence. Compare **Original** and **Proposed** before moving on.
- Moving to another frame or channel, playing a preview and choosing **Apply** all accept the last value you typed. If the field is empty or the number is invalid, AUdit keeps you on that sample. Correct it or cancel the repair.
- **Previous Jump** and **Find Next Jump** stop at the second of two samples whose difference reaches **Minimum jump**. A sharp musical attack can also cross that threshold.
- To replace a damaged stretch, go to its first frame, enter the length in **Repair frames**, check the first and last frames shown below the field and choose **Interpolate**. AUdit draws a straight line between the intact samples on either side. You need one intact frame at each end.

Choose **Context** to set how much audio plays on each side. Compare **Play Original** with **Play Repair**. Choose **Difference** to hear only what changed in that passage. **Stop** ends playback.

**Undo** reverses one stroke, typed change or interpolation. **Redo** restores it. Look at the number of changed frames to check the extent of the repair. A change on two channels at the same frame counts once. **Revert All** clears the pending changes. You can undo that too. **Apply** makes all the repairs in one undoable edit. **Cancel** leaves the sound alone.

### Inspect frequencies in a waveform

Choose **View → Show Spectrogram** to see frequencies in hertz below the waveform. Time runs from left to right, and a brighter patch means a higher level. Both panes share the playhead, brackets and time range. The spectrogram starts hidden and follows the first selected channel when you show it.

To view another channel, choose **View → Spectrogram Channel…**. Pick a channel or **Follow Edit Channels**, then click **Set Channel**. Click **Cancel** to keep the current view. Drag the divider to give either pane more room. You can also use **Increase Spectrogram Height**, **Decrease Spectrogram Height** or **Reset Spectrogram Height** in **View → Spectrogram Height**.

![A spectrogram below a stereo waveform. Four handles outline the selected frequency band.](images/spectrogram.png)

Click a point to see its time and frequency. For an exact reading, double-click the point or choose **View → Inspect Spectrogram…**. Enter a **Sample frame** and **Frequency (Hz)**. AUdit shows the channel, time, nearest measured frequency and level in dBFS. **Show Point** marks the position and brings it into view. Click **Close** to return to the spectrogram. Zoom in to examine brief sounds such as clicks.

**Inspect Spectrogram** also shows the FFT size, hertz per bin, window duration and time step. If a frequency limit exceeds what this recording can show, the inspector gives the available range.

![The spectrogram inspector showing a measured tone, its level and the transform resolution.](images/spectrogram-inspector.png)

Drag across to set the time brackets and clear any frequency range. Drag across and up or down to mark a box in time and frequency. For exact bounds, open **Edit → Selection → Set Spectral Selection…**. Enter **Start frame**, **Finish frame**, **Low frequency (Hz)** and **High frequency (Hz)**, then click **Set Selection**. These time bounds also set the waveform brackets. You can still move the edit brackets on their own. **Clear Spectral Selection** clears the frequency range and keeps the brackets.

To adjust one edge of the box, drag its round handle. The other three limits stay in place. **Set Spectral Selection** shows the time, channel and the frequency bins used for display and repair. A warning appears if the band is narrower than one repair bin, the window extends beyond the selected time or the display hides part of the band. A repair affects only selected frames.

Choose **Solo Selected** to hear the band or **Remainder** to hear the rest of that channel. Switching between them keeps your place. Choose **Stop** before editing the bounds, or change a field to end playback. The same two buttons in **Attenuate Spectral Selection** let you compare the band with the original, proposed repair and removed signal.

![A one-second spectral selection between 58 and 67 Hz with its display and repair bins.](images/spectral-selection.png)

With the playhead on the unwanted sound, choose **Find Tone at Playhead** in **Set Spectral Selection**. AUdit suggests a band around the strongest distinct narrow peak on the spectrogram channel. VoiceOver reads its frequency, level, channel and marked duration. Broad noise or silence can produce no result. Check the frequency and time fields before choosing **Set Selection**.

![Find Tone at Playhead measured a 62.5 Hz tone in channel 2 without moving the brackets.](images/spectral-tone.png)

To reduce hum, select the affected channel, frequency band and time span. The span must cover at least three frames. Choose **Effects → Attenuate Spectral Selection…** and set **Attenuation (dB)** from 0.1 to 60 dB. The default is 18 dB.

Compare **Original**, **Processed** and **Removed Signal**. The preview pauses the document and plays only the selected channel, using your effect preview settings for up to 30 seconds. Click **Stop** to end the preview, **Cancel** to leave the audio unchanged or **Apply** to process the selection. AUdit fades the treatment in and out at the selection edges. Other channels and frames remain intact. **Edit → Undo** restores the original.

### Follow a tone and rebuild a damaged band

In **Attenuate Spectral Selection**, enter distinct **Harmonics** from 1 to 32 separated by spaces. The default **1** is the selected band. For a 50 Hz hum, **1 2 4** targets 50, 100 and 200 Hz. Each band must fit below half the sample rate. Choose **Harmonic to audition** and **Hear Harmonic** to isolate one before processing. **Removed Signal** plays the combined difference.

If the pitch varies, turn on **Follow frequency drift**. Start with a narrow band around the tone at the beginning of the selection. Listen for places where the tracker follows another, stronger sound. A preview near the end may take longer to start because AUdit traces the tone from the beginning.

Turn on **Reconstruct from nearby audio** to fill the affected bands from the nearest complete analysis window before or after the selection. Leave some clean sound on at least one side. When both sides are available AUdit blends them. **Attenuation (dB)** controls how much original sound remains. Use **Processed** to check the result before applying it. Both options start off.

![Spectral repair settings and the controls for hearing one harmonic, the original, processed and removed sound.](images/spectral-repair.png)

### Navigate by SMPTE timecode and follow a video

Choose **View → Timecode and Video Reference…** with a sound or project open. This window stays with that document. **View → Read SMPTE Timecode** reads the playhead in hours, minutes, seconds and frames with VoiceOver. It can have its own shortcut.

1. Choose a **Frame rate** that matches the picture. The options are 23.976, 24, 25 (the default), 29.97, 29.97 DF, 30, 50, 59.94, 59.94 DF and 60 fps. Enter two digits for each field, as in **01:00:00:00**. Use **01:00:00;00** for drop-frame timecode. Drop-frame timecode skips numbers at the start of each minute except every tenth minute. One minute in, the first valid label is **00:01:00;02** at 29.97 DF or **00:01:00;04** at 59.94 DF.
2. Enter **Audio start** (the timecode at sample zero) and **Video start** (the timecode at picture frame zero). Both default to zero. If the waveform has a broadcast timestamp, **Use Broadcast Time** sets the audio start to the frame containing that timestamp. Choose **Set Clock**. This leaves the broadcast metadata unchanged. Projects save the clock settings. A waveform retains them until you close its window.
3. Enter **Go to timecode** and choose **Go**. **Previous Frame** and **Next Frame** step to the first audio sample of each picture frame. Timecode wraps at 24 hours. Go chooses the first occurrence from the start. **Read Timecode** speaks the current label.
4. Choose **Open Video…** and select a local movie. Its sound is muted. Use **Play**, **Mark Start**, **Mark Finish** and **Stop**, or return to the editor to work normally. The picture follows the audio position. **Outside video range** means there is no corresponding picture. For a precise check, stop and step through the join.
5. **Remove Video** detaches the picture. The movie and its file path stay outside the project and exported audio. Choose the movie again when you reopen the panel.

![Timecode controls at 25 frames per second with separate audio and video origins and a two-frame seek.](images/timecode.png)

## Transport and playback ranges

Click **Play** to listen from the playhead. **Play or Pause** toggles playback. **Pause** leaves the playhead at the point you hear. Use **Stop** to stop the transport or **Transport → Stop and Return** to go back to where playback began. Use **Rewind** and **Fast Forward** to hear the sound as you move. To hear a mistake again, pause, wind back and play. The brackets stay put.

![A narrow waveform window. Both bracket buttons precede Record. The playhead and selection times appear below the transport.](images/transport-controls.png)

In a waveform, press **Shift+J** to slow playback or **Shift+L** to speed it up. Each step divides or multiplies the speed by 1.25. The range is 0.125× to 16×. **Shift+K** restores normal speed. These commands are in **Transport → Playback Speed**.

Turn on **Preserve Speech Pitch** in that submenu to keep voices at their original pitch. This limits playback to 0.5×–2× and moves the current speed to the nearest limit if necessary. The setting starts off in each window. Winding and held-key slow playback still change pitch. The brackets refer to the original recording at every speed. To change the speed of an exported file, apply an effect.

For half speed in a waveform or project, use **Transport → Slow Playback Forward** or **Slow Playback Backward**. Playback goes on until you pause, stop or reach the edge. To play for as long as you hold a key, hold **K** and press **L** to go forward or **J** to go back. Release either key to pause. With **K** still down, press either direction to go on. Press and release **K** on its own for **Play**.

### Edit while listening

During ordinary forward playback, mark a passage with **[** and **]** and press Delete. If you’ve already heard that passage, playback follows the same sound at its new position. If you’re inside the cut, you hear the join. A cut ahead of you leaves your position alone. You can paste, undo and redo while listening. Audio already queued for the output device finishes first.

In a project, playback resumes at the same point on the mix timeline when an edit rebuilds the mix. A change of format or a plug-in that needs to prepare its audio can cause a short pause. Playback stops if you remove the rest of the playing range. Winding, loop sequences and separate previews have their own boundaries. Start them again after an edit.

### Move the playhead and audition a passage

Under **Transport → Navigate**, choose **Go to Beginning** or **Go to End** to move to a file edge. Choose **Go to Selection Start** or **Go to Selection Finish** to move to a bracket. **Seek Backward** and **Seek Forward** use your seek step. **Skip Backward** and **Skip Forward** use your skip step. **Seek Backward by Time** and **Seek Forward by Time** jump from a tenth of a second to an hour. **Find Audio…** goes to the next sound on a selected channel that meets **Audio threshold (dBFS)**. The threshold starts at −40 dBFS. Try a lower value if it skips soft speech.

**Transport → Play Selection** plays from the start bracket to the finish. **Transport → Preview Cut** plays the cut with your current gap setting. Under **Transport → Playback Ranges**, **Preview Before Start** and **Preview Before Finish** use **Bracket preview (seconds)** to play the lead-in to each edge. **Play from Selection Finish** plays from that bracket. **Play from Pointer** starts under the pointer.

**Play One Second Before Playhead** (**Option+[**) and **Play One Second After Playhead** (**Option+]**) play forwards on the chosen side. **Audition Around Playhead** plays up to a second on each side in one pass. At the beginning or end of the file, you hear only the available audio. These previews leave the playhead and brackets in place. Use **Stop** to end a preview early. You can assign keys to **Audition Around Playhead** and **Stop and Return** in **Keyboard Shortcuts…**.

### Keep a separate preview range

In the waveform window, choose **Edit → Selection → Draw Preview Range** and drag across the passage you want to hear. The edit brackets stay in place. To set precise boundaries, choose **Transport → Playback Ranges → Set Preview Range…** and enter **Preview start** and **Preview finish** in frames or seconds. The finish is the first frame outside the range. You can also move the playhead and use **Set Preview Start** or **Set Preview Finish**. Moving one edge past the other collapses the range to a point.

Once the range has audio, use **Play Preview Range** or **View → Zoom → Zoom to Preview Range**. **Clear Preview Range** removes it. Editing the waveform clears it too. You can hide the dashed line in **Settings → Editing** or bind any of these commands in **Keyboard Shortcuts…**.

![The dashed Preview Range overlaps a blue editing selection. Both ranges stay on screen.](images/preview-range.png)

### Measure a cut

Choose **Transport → Playback Ranges → Measure Preview Cut…**. For a whole project use **Tracks → All Tracks → Measure Preview Cut in All Tracks…**. The report uses your cut preview times and compares lengths, sample peaks and RMS levels. In a project it measures the mix. **Possible abrupt join** means the sample step at the cut reached the limit in **Settings → Playback → Cut preview**. If you turn on integrated loudness and the sound can be measured, the report shows it too. Close it to return to the edit.

### Set up three playback buttons

Choose **Transport → Playback Ranges → Play 1**, **Play 2** or **Play 3**, or press **F2**, **F3** or **F4**. By default, these play **Entire file**, **Selection** and **Continue to end** respectively. Repeat the same command to stop.

To change what each button plays, open **Settings → Playback → Play regions and repeats**. Choose a region and set **Loop passes** to 1–999, or 0 to repeat until you stop. The default is one pass.

- **Entire file**, **Selection** and **Visible range** play those spans. **View to end** plays from the left edge of the view to the end of the file.
- **Continue to end** plays from the playhead. **Continue to finish** goes to the finish bracket. If the playhead has reached that edge, it starts at the start bracket. **From selection finish** plays the rest after the far bracket.
- **Up to selection start** or **Up to selection finish** plays the lead-in to that bracket. It uses the bracket preview length.
- **Unselected audio** skips the selection. It uses the view if it contains the whole selection and has room beyond it. In other cases it uses the whole file. **Loop point (audition the join)** plays the end of the selection into its start.
- **Intro, loop selection, end** plays the lead-in once, repeats the marked span, then plays the tail.

### Control the listening output

Open **Transport → Playback Output…** to set listening volume, balance and **Playback channel mode**. Choose **Stereo**, **Mono**, **Left to Both** or **Right to Both** for a stereo sound or mix. Use the last two choices to check one side in either ear. The name above the controls follows the active document.

![Playback Output for the Interview project, with mono playback through the speakers and a different output pair ready for the next start.](images/playback-output.png)

In a project, the mode applies to that project. **Use AUdit Setting** removes the override. For an ordinary waveform, changing the mode changes the AUdit setting. Volume and balance apply to all windows on this Mac. **Reset Volume and Balance** restores full volume and centres the balance. **Reset Listening** also restores stereo for this document. With VoiceOver, the buttons describe the settings they restore.

**Playing through** shows the device and channels in use. **Next playback** shows where playback will start next. These can differ if you change devices or reconnect an interface while listening. **Mac fallback** means the chosen interface is missing and AUdit can use the Mac output instead. Stop and restart playback to switch to the new route.

Use **Transport → Control Window** for a floating waveform transport. If a waveform job gives you a **Cancel processing** button in the header, click it or choose **Transport → Cancel Audio Processing**. Commands that need the edited samples come back when the job ends.

## Use the audio clipboard

Drag over the sound to mark what you want. Click **Copy** in the waveform toolbar or press **Command+C** or **Control+C**. Waveforms and projects share the last audio you copied or cut.

![Cut, Copy and Paste in the waveform toolbar.](images/clipboard-toolbar.png)

### Save a sound in a clipboard slot

1. Copy the sound or project passage. Press **Command+Shift+V** or choose **Edit → Audio Clipboards…**.
2. Pick one of the nine slots with the arrow keys. With VoiceOver, interact with **Saved clipboards** to hear the name, duration, channel count and sample rate. Type a name in **Clipboard name**. Leave it blank to use the slot number.
3. Click **Store Current Clipboard**. If the slot is occupied, confirm **Replace**. You can rename a stored sound later with **Rename** or delete it with **Clear…**. If a slot says **Unreadable**, clear it to reuse the slot. This deletes any audio still in it.
4. Choose **Play** to hear the slot independently of the current clipboard. Turn on **Loop** before you play to repeat it. Choose **Stop** to finish.
5. Press Return or choose **Recall** to make the slot the current audio clipboard. You can now paste into any document. **Cancel** closes the window without recalling audio. It leaves any slots you’ve already saved in place.

Use **Search Clipboards** to find a number, name or audio format. **Sort by** offers **Slot**, **Name**, **Duration** and **Reverse order**. **Reveal** shows the stored waveform. Choose **Hide** to collapse it. Searching, looking at a slot or listening leaves the current clipboard alone.

After **Store Current Clipboard** or **Recall**, the editor shows the active slot beside the time readout. In a small window, point to its number or use VoiceOver to hear the name, duration, channels and rate. Click the readout to return to the list. Copying other audio clears the link to the slot and leaves the saved sound in place.

![Nine clipboard slots with the selected sound’s name, storage, playback and paste controls.](images/audio-clipboards.png)

To use a slot straight away, choose **Paste** or **Mix**. In a waveform you can also choose **Replace Selection** or **Overwrite**. These actions recall the slot and close the window. In a project, **Mix** adds a separate track at the playhead. **Paste** inserts the original clips and gaps when the project rate matches. At another rate, or in a waveform, AUdit uses a mix of the copied tracks.

Slots stay on this Mac after you quit. A project slot keeps the source files for its clips, including sound outside the copied range. Clear the slot if you no longer need those recordings. [Clipboard keys](#keys-in-audio-clipboards) work when you’re outside the name field.

### Paste into a waveform

Position the start bracket where you want to insert the copied audio and choose **Edit → Paste**. For other destinations, open **Edit → Clipboard Operations** and choose **Paste at File Beginning**, **Paste at File End**, **Paste at Selection Finish** or **Paste into New Sound**.

The same submenu offers three ways to paste over existing audio.

- **Replace with Clipboard** swaps the marked span for the copy.
- **Overwrite with Clipboard** starts at the start bracket and writes over the same length as the copy.
- **Mix Clipboard** adds the sound to the audio at the start bracket.

AUdit changes the pasted sound to match the file’s sample rate and channels. When you paste all channels, named markers come with the sound. They also follow edits that move time across all channels, such as Reverse. If a moved mark lands on one you left intact, the mark at that spot keeps its name. Edits on just some channels keep the shared marks in place.

### Copy or paste clips on a timeline

Mark a range and select the tracks you want to copy. **Edit → Copy** keeps their clips and gaps. Move the playhead and choose **Edit → Paste**. You can press **Command+V** during play to place the copy where you hear it.

When you paste a waveform into a project, AUdit creates a clip on the first selected track. In an empty project it creates a track. If the sample rates differ, AUdit converts the sound in the background and keeps the paste point where you set it.

Copy a single track to paste its audio into a waveform or use it in **Noise Reduction** or **Censor Tone**. The copy includes clip gain, fades, overlaps and gaps. If you copy several tracks, paste them into a timeline.

### Trim the ends or blend a join

**Trim Beginning** removes audio before the start bracket. **Trim End** removes audio after the finish bracket. If you select only some channels, trimming replaces the unwanted audio with silence so the channels stay in sync. **File → Save Selection As…** saves the selected passage and channels in a separate file.

To smooth the join after a cut, choose **Edit → Selection → Blend at Bracket…**. Pick **Start**, **Finish** or **Both**. Set the overlap in seconds and choose a linear or equal-power fade. If all channels are selected, each join shortens the file by the amount of overlap. **Start** also works when both brackets sit at the cut.

![Blend at Bracket showing the available overlap and fade curve.](images/waveform-blend.png)

## Work on one stereo channel

In a stereo waveform, use **Edit channels** beside the playback buttons. Pick **Both Channels**, **Left Only** or **Right Only**. In a project, open **Selection** below the timeline. Under **Edit target**, choose **Select All Channels**, **Left Only** or **Right Only**. The brackets and playhead stay put, and **Edit → Channels** has the same commands. In a sound with more than two channels, the button shows the selected channels or a count such as **4 of 6**. Click it to choose channels. At least one must stay selected. Choose **Done** to return to the waveform.

In the waveform, press **Control+Shift+L** to toggle the left channel or **Control+Shift+R** to toggle the right. Press **Control+Shift+B** to bring back all channels.

![Left Only is selected. The left waveform is bright and the right is dim.](images/stereo-channel.png)

### Remove hum from the right channel

1. In a project, click the affected track first. Choose **Right Only**. Mark a spot that has the hum and no sound you want to keep. Choose **Effects → Copy Noise Profile**.
2. Mark the passage to clean, or press **Command+A** for the full length. Open **Noise Reduction…** and select the clipboard noise profile. Check the target at the top of the effect panel. **Peak Normalise…** and **Apply Plug-ins to Selection…** follow the same channel choice. **Tools → Read Aloud → Read Edit Target** also reads the time range.
3. Turn on **Preview with other channels** to hear the untouched side with the result. In a project, use **Preview with project mix** to hear backing tracks and master effects. Turn it off to hear just the target. Click **Apply** once the preview sounds right.

A repair leaves other clips that use the same source in place. If you select several tracks, Apply changes the marked passage on each affected track in one undo step. The effect panel names the track it measures.

## Find audio, insert silence and audition loops

Choose **Transport → Navigate → Find Audio…**. Pick **Audio** or **Silence** and a **Channel rule**. Choose **One channel** to search just one of the channels selected for editing. Set the level and minimum duration. Check the sentence below the fields to see which channels and levels will count.

Click **Find** to list matches. The first result contains or follows the playhead. Use **Previous** and **Next** to step through them. Each match shows both times and its length in frames. **Listen** plays it without moving the playhead or brackets. Choose **Stop**, or move to another match to stop. **Go to Match** moves to the start. **Select Match** also sets the brackets. **Cancel** leaves the edit where you started.

After going to a match, repeat the same search to continue with the next one. Changing the channel, level or any other search option includes the passage at the playhead again.

To mark separate sounds, select a passage and choose **View → Markers → Auto Mark…**. Set the level and the silence needed between sounds. Choose **Count Markers**, then check the matches with **Previous**, **Next** and **Listen**. **Add Markers** keeps existing markers and adds the new ones. Find Audio and Auto Mark each remember their own settings.

![Automatic marker search with the number of new markers, the matched range and playback controls.](images/auto-markers.png)

![Find Audio from Playhead showing a silence match on one channel and the controls for moving between matches.](images/find-audio.png)

To add a gap at the playhead, choose **Tools → Generate → Insert Silence…**. AUdit selects the new silence. This also works in an empty sound.

### Preview a cut or a loop

- To hear a join before you cut, mark the audio and click **Preview Cut**. You can also press **Option+P** or find it under **Transport** or in the waveform context menu. With **Close gaps automatically** on, you hear the two sides joined. With it off, you hear silence on the affected tracks or channels. The waveform plays the chosen channels once. A project plays the proposed edit in the full mix. The brackets stay put. You need audio on at least one side.
- To hear a loop join, set **Play 1**, **Play 2** or **Play 3** to **Loop point (audition the join)** under **Settings → Playback → Play regions and repeats**. **Unselected audio** plays across a gap. **Intro, loop selection, end** plays the lead-in and tail once, with as many repeats in the middle as you set. Set **Loop passes** to zero to repeat until you stop. Use the same Play command to stop.

**Settings → Playback** has separate controls for the skip step and the bracket preview length. Open **Cut preview** and turn off **Use bracket preview duration on both sides of a cut** to set different times before and after a cut. In **Settings → Editing**, choose a zero-crossing radius and reference channel if you use bracket snapping. The first selected channel is the default. Leave snapping off to keep the frame where you set a bracket.

## Arrange the waveform window

Choose **View → Customise Toolbar…** to add, remove or rearrange buttons. Both editors start with Undo, Redo, Cut, Copy, Paste, zoom, analysis and inspector buttons. Projects also have Add Track and Mixer. You can put the selection brackets on the toolbar as well as the transport. Control-click a waveform effect button to choose a preset.

![Appearance settings with the channel arrangement, time and amplitude rulers, zoom and scrolling options.](images/settings-display.png)

Open **Settings → Appearance → Channels, rulers and scrolling** to stack or overlay channels. Set the time and amplitude rulers, marker colour and per-channel meters. The bar shows the current reading. The thin tick marks the highest reading held. Use **Tools → Read Aloud → Read Channel Levels** to hear the levels. Save a named layout to keep these choices with the window size and toolbar. Use **Transport → Playback Output…** to change listening volume and balance.

### Read and change the selection

The transport below the editor includes Rewind, Play or Pause, Stop, Fast Forward, the start and finish brackets and Record. Mark a passage to see **Play Selection** and **Preview Cut**. With VoiceOver, find these buttons in **Transport controls → Selection playback**. If **Draw Preview Range** is on, its button stays available here even when the selection is empty.

For more commands, choose **Edit → Selection** or Control-click the waveform or a track and open **Selection**.

The status bar shows the playhead, duration, selection and levels. A point selection shows one time. Click the selection times to change them or click **Length** to hear the measurement. With VoiceOver, interact with **Time, selection and levels**. The meters follow the selection even when the window is narrow enough to put them on the line above it.

![A compact project with the selection brackets beside the transport and the measurement in the status bar.](images/project-transport.png)

Choose **View → Selection Playback Controls** or **View → Transport Controls** to hide or restore buttons. The times and levels stay visible. **View → Restore Visible Controls** (**Command+Option+Shift+0**) puts the transport at the bottom and restores selection playback, the overview, meters and track headers.

### Check what a cut will change

Click the information button beside the selection times or choose **Edit → Selection → Selection Details**. Check the start, finish, selected channels or tracks, clipboard and predicted duration after a cut. Enter a frame number in **Start** or **Finish** and press Return to move a bracket.

- In a waveform, **Select Channels…** lets you change the target. Read the peak and RMS for each selected channel in dBFS. Closing a gap on only the left channel moves the following audio earlier on that side. Silence fills the end of the left channel so the right channel stays in place.
- In a project, choose **Track Status** to change the selected tracks. **Review all tracks** checks the equivalent command under **Tracks → All Tracks** without changing the selection. A locked track in the target blocks the cut.
- **Close gaps automatically** changes the Editing setting for subsequent cuts and deletions. Choose **Back to Editor** to continue editing without making a cut.

![Selection Details for the left channel. The right channel is excluded.](images/edit-target.png)

![Selection Details showing the effect of a cut that leaves a locked guide track in place.](images/project-target.png)

### Use the inspector

Choose **View → Inspector** (**Command+Shift+I**) or click the inspector button in the toolbar. Use the pop-up menu at the top to choose a page. **Follow Selection** changes the properties in view as you select a passage, track, clip or marker. With nothing selected, it shows the document. Press Return or Tab to apply a field, Escape to discard your typing and **Command+Z** to undo an edit.

- **Document** shows the duration, frame count, sample rate and format. Edit the title, artist or album of a sound here. Enter 8,000 to 384,000 in **Resample (Hz)** to change the whole sound. The playhead, brackets and markers stay at the same times. Resampling renders any editable rack into the audio. Undo restores the rack. To keep the original, choose **Export Audio…** and set the rate there. Choose **File Information…** for other tags and cover artwork. In a project you can edit **Master gain (dB)** or open **Master Plug-in Chain…**. Choose **Playback Output…** to check your listening route. The history buttons open Edit Status, Undo History, the analysis window and Activity.
- **Markers** lists markers by name and frame. Choose one to edit **Name** and **Position (frames)** or use **Go to Marker** to move the playhead. A source marker uses the clip’s position on the timeline. Moving or renaming it affects every clip that uses that source. Unlock those tracks first.
- **Move to Window** opens the inspector in a separate window. **Dock Inspector** puts it back. When the editor is narrow, click **Inspector** in the row below it to see the full inspector. **Back to Editor** brings the waveform or tracks back. **Close Inspector** hides the inspector.

![A waveform and the Document page with the sample rate and editable file information.](images/inspector-document.png)

## Find commands and customise shortcuts

Use the [default shortcuts](#default-keyboard-shortcuts) as soon as you open a sound or project. You can look up a command by name, try a key without changing the document or save your own layout.

### Practise keyboard editing

Choose **AUdit → Open Keyboard Practice Sound** to open an untitled eight-second stereo melody. Each note has a marker. The third and sixth notes also have named ranges. Try [reviewing two cuts](#review-an-interview-from-the-keyboard), then close the sound without saving to start again.

Choose **AUdit → Shortcut Help** to explore a key without performing the command. AUdit displays the window, key, action and availability. VoiceOver reads the result. Try holding **K** and pressing **J**. Text entry and VoiceOver navigation remain available. Press **Escape** to exit before editing. macOS can intercept system shortcuts before AUdit receives them.

![Shortcut Help showing the actions available while holding K in a waveform.](images/shortcut-help.png)

#### Alternative keys for common edits

Use the brackets to mark a passage as you listen. If you prefer to keep one hand on the letter keys, **I** and **O** also mark the start and finish. Press **M** to add a marker without changing the selection. You can use either **Command** or **Control** with **X**, **C** and **V** to cut, copy and paste in the editor.

On some keyboards, hold **Fn** to use the function keys. **Control** and **Command** are separate modifiers. If you use VoiceOver, keep its modifier keys free.

### Find commands and settings

Press **Command+Shift+P** or choose **AUdit → Run Command…**. Type part of a name, a menu path or a task. Use the arrow keys to choose a result. Check its location and the action below the list, then press **Return** or choose **Run**. Press **Escape** to go back without running anything.

- Type “remove background noise” to open **Noise Reduction…**. “Save as MP3” opens **Export Audio** with MP3 selected. Choose where to save the copy. “Change microphone” opens the waveform recording input in Settings.
- Search for a setting by name. In a project, check whether the result says **Project Settings** or **AUdit Settings** before opening it.
- Type the name of an effect, plug-in, preset, saved layout, export setup or macro. A plug-in opens in a chain so you can check its settings before you apply it. A macro runs when you choose it.
- Type the name of an open document to switch to it. A track result moves focus without changing the selected tracks. A marker result moves the playhead. To find a topic in this guide, include “Help” in the search.

If a command is unavailable, the explanation below the list tells you why. For **Effects Rack**, **Align Recording** and **Restore Speed** in a project, focus an unlocked track and put the playhead inside a clip. If the track is locked, the explanation names it. Click **Read Explanation** or, with the unavailable command selected, press **Return** in the search field to hear the explanation.

**Pin** moves a command ahead of equally close matches in every document on this Mac. **Pin in Project** adds it to the current project. Save the project to keep that choice. A command pinned in both places appears once, with both labels. **Unpin** and **Unpin in Project** remove the corresponding pins.

**Recent searches**, beside the search field, recalls up to ten searches that led to a command. Among equally close matches, recent commands follow pinned ones. Choose **Clear Recent Searches and Commands** to clear both lists on this Mac. Your pins and shortcuts stay in place.

Choose **Shortcut…** to assign a key or **Help** to look up the command in this guide. A shortcut assigned to **Copy Selection to File…** still opens **File → Save Selection As…**. Use **Settings → Editing** to show or hide unavailable commands and shortcut labels. To control the tips that appear when you hover over a control, use **Settings → Accessibility → Show help tags**.

![Run Command with the Shortcut, Help and Run buttons beneath the matching commands.](images/run-command.png)

![Preview Cut in All Tracks is unavailable. AUdit says to unlock Music in Track Settings and offers a button to read the explanation.](images/command-reason.png)

Press **Command+Comma** for AUdit Settings. Choose a category in the sidebar or type a name or task in the toolbar’s **Search settings** field. Try “headphones” or “arrows”. Choose a result to go straight to its control. To see just your changes, turn on **Show changed settings**. [Compare or reset settings](#change-audit-settings)

Try a search for **MP3 target bitrate**. If the current MP3 mode uses a quality setting, AUdit tells you which modes take a bitrate and puts focus on **MP3 mode**. The search keeps your other encoder choices in place. **Show changed settings** lists each field that differs. Reset one field to keep the other values for that format. You can also reset one VoiceOver speech setting at a time.

In **General**, pick what AUdit opens on launch. Choose **Editor** to focus the wave or track lane, or **First available control** to use the window’s tab order. With **Editor** selected, focus starts on **Import Audio…** in an empty project. When you return to a window, it keeps its focus. Use General to bring back either the layered-save warning or the VoiceOver shortcut warning.

Use **Display** to set the zoom at open and how the view follows the playhead. Set the overview height, bracket colours and line width, meter floor and peak hold. Named layouts store these choices. When you reopen Settings, it shows the last section you used.

### Assign keys to commands and controls

When a control has keyboard focus, choose **AUdit → Assign Shortcut to Focused Control…**. The shortcut editor opens at that action. You can assign keys before opening a tool. For instance, search for **Sample graph** and assign keys to **Focus**, **Increase** and **Decrease**. Search for **Repair length** to adjust the interpolation length. In **Export Timeline**, assign a key to focus **Format** or choose a format such as **AAF** directly. In **Effects Rack**, assign **Previous Step**, **Next Step** or a parameter of the selected step. Use **Refresh Controls** for controls that appear only in a particular panel or plug-in.

In **AUdit → Keyboard Shortcuts…** or **Settings → Keyboard Shortcuts**, search for a command by name or key. If you can’t find a button, open its window and click **Refresh Controls**. To include the actions in a context menu, open that menu once. Look for **Open Menu** to assign a key to the menu itself. You can also assign keys to individual choices in a pop-up menu and use them while the menu is closed.

Use the window name and the action to tell results apart. For example, a key can press a button, focus a field, change a value or run a VoiceOver action. A key for a control works when the control is available. The generic plug-in editor also lists the plug-in’s published controls.

To jump to a setting, search for its name and choose the **Show** action for **AUdit Settings** or **Project Settings**. For example, **Show Editing › Minimum sample jump** takes you to that field from any pane in the chosen window. It leaves the value alone. If you want a key to operate a control in the current pane, choose its **Focus**, **Activate**, **Increase** or **Decrease** action instead.

![Keyboard Shortcuts with Play or Pause selected, the search field above the list and binding controls below it.](images/settings-shortcuts.png)

1. Search for **Delete Selection** and select it. Click **Add Shortcut…**, click **Record Shortcut**, then press **D**. Click **Assign**. The row now lists **Backspace, Forward Delete, D**.
2. To change one of the keys, choose it under **Edit Shortcut**, enter the replacement and click **Save Change**. To drop just that key, choose it under **Remove Shortcut**. You can search for a key by name, such as “Forward Delete”.

### Save shortcuts and resolve conflicts

Editing **Default** creates a custom copy. To name a layout before changing any keys, choose **Manage → Duplicate Preset…**. Enter a **Preset name** of up to 80 characters and click **Duplicate** or press Return. AUdit selects the copy. Choose **Default** in the preset list to return to the factory keys.

![Duplicate Shortcut Preset with Interview entered as the new name.](images/shortcut-copy.png)

If a preset already has that name, the field keeps what you typed. Edit the name or press Escape to cancel. Capital letters alone don’t distinguish two names.

![The message under the field explains why the name Default is already in use. Duplicate is unavailable.](images/shortcut-copy-error.png)

To check a layout after an update, change **All actions** to **New defaults**. Select a row to see where its keys came from. **Conflicts** shows which command kept a key. Choose **Unavailable now** to find commands that need another window, a selection or a different tool. Click **Refresh Controls** to check again.

When you open or import an older layout, AUdit adds new shortcuts if the action has no saved assignment and the key is free in that window. Assignments you’ve changed or removed stay as you left them. For example, if you’ve already given **Shift+X** to another editor command, that command keeps it. You can assign a different key to **Stage Cut from Selection**.

If the shortcut is in use, AUdit names the other command. **Reassign** removes the key from that command and assigns it to the new one. Click **Cancel** to keep your existing shortcuts. Controls in separate windows or context menus can share a key. A menu and its submenus share one set of keys.

Choose **Manage → Export Preset…** to save a copy of your layout. **Import Preset…** and **Restore Default Preset** show your current keys on the left of the arrow and the proposed keys on the right. Search for an action or a key. Select **Include unchanged new defaults** to check keys that match your current layout. Click **Cancel** to leave everything as it is.

![Import preview showing a key assigned to Generate Tone, a cleared key in Review Staged Edits and the resulting conflict for Stage Cut from Selection.](images/shortcut-changes.png)

Check the name before clicking **Apply Preset**. A preset with the same name replaces the saved one. An imported copy of **Default** appears as **Default (Imported)**.

Letters and ordinary navigation keys stay in the text field while you type. Function keys can still run app commands. **New Sound**, **Open…**, **Settings…** and other commands that don’t need a document work after you close the last window.

You can change or remove **Command+Q**, **Command+H**, **Command+Option+H** and **Command+M**. Each of these keys is reserved for its original command. An older preset inherits the key if it has no entry for that command. AUdit also checks for shortcuts reserved by macOS.

To bind a letter or symbol, use **Add Shortcut…** and press it on its own. Or choose it in **Key** with no modifier boxes checked. If Shift or Option types the symbol, record that key and open **Key**. Choose the entry marked **without modifiers** to bind the symbol itself. If you set a key for the exact modifier and letter combination too, that one takes precedence.

To set a pair of keys for **Slow Playback Forward** or **Slow Playback Backward**, pick the first in **Held Key**. Record or pick the second. Hold the first and press the second to play. Release either to pause. Set **Held Key** to **None** for one shortcut that starts slow play until you stop it.

If you use Control+Option as the VoiceOver modifier, shortcuts with those keys can conflict with VoiceOver commands. If you bind a key with those modifiers, click **Use Anyway** to keep it or **Cancel** to leave the old keys. Select **Don’t ask again** and click **Use Anyway** to skip the warning on this Mac. Use **Manage → Warn About VoiceOver Shortcuts** to bring it back. Import gives the same warning and lists the keys or counts them. If VoiceOver takes a key while you record it, use the **Key** picker and tick the modifiers. VoiceOver or macOS may still take the key in the editor.

## Check the edit status and use VoiceOver

### Read and hear the current edit

If playback or an edit fails, the warning appears at the bottom of that document. You can continue editing. Choose **Details** to read or copy the full messages, then **Hide Details** to return to one line. Choose **Dismiss Warnings** (×) to clear the list. Starting playback again clears the playback warning.

![A warning expanded below the waveform, with Hide Details and Dismiss Warnings beside the message.](images/editor-warning.png)

VoiceOver announces a new recording problem once per input and channel during a take. A later time for the same warning does not trigger another announcement. If you have set a repeat interval for clipping, you can still hear a reminder. Use **Edit Status** to review warnings.

For a summary you can read, copy or follow on a Braille display, turn on **AUdit → Settings… → Accessibility → Enable Edit Status readout**. With a sound or project open, choose **Window → Show Edit Status** or press **Control+Shift+I**.

![Edit Status shows the paused playhead, selection, edit target, last edit and a warning that input 2 reached full scale.](images/edit-status.png)

The window shows the playback state and position, selection start, finish and length, edit target, last edit and any warnings. By default these values stay still while you read.

- Choose **Refresh** to take a new reading. To follow playback automatically, turn on **Update Edit Status during playback** in Accessibility settings. This disables **Refresh**.
- Choose **Copy Status** to copy the displayed text. Click **Close** or press Escape to return to the editor.

### Explore the waveform with VoiceOver

With VoiceOver, interact with **Full File Overview** to hear the duration, channel format, visible range, strongest peak and where the sound starts and ends above the activity threshold. The threshold is −60 dBFS by default. Interact with **Waveform Editor** to hear the playhead, brackets, selection length, selected channels and peaks in view. Zoom in to check a shorter passage. AUdit identifies empty sounds and digital silence.

### Choose what to hear while editing

In **AUdit → Settings… → Accessibility**, choose a **Transport state** and turn the events you want to hear on or off. By default, VoiceOver confirms bracket and delete commands in all states. When playback is paused or stopped it also reads the playhead position after a seek. Hold an arrow key to hear the first move and the position where you release it. Drag in the overview to hear where the playhead lands.

Choose seconds or sample frames, the precision in seconds and whether bracket and marker announcements include a position. Add marker, track and channel details in the order you want to hear them. Use **Hear Example** to check the format, **Hear Announcement Example** to check events for the selected state and **Hear Waveform Example** to check the activity threshold.

You can also [choose how often to hear positions, levels and clipping warnings](#accessibility). To request a reading at any time, use **Tools → Read Aloud**. In a project, **Read Channel Levels** gives peaks for the master outputs and selected tracks at the playhead. The master reading includes master gain and inserts.

## Set up a multitrack recording

### Record the first track

1. Choose **File → New → New Project**. In an empty project, press **F9** or click **Record…**. The **Set Up Recording** sheet opens with **Record on a new track**.
2. Choose **Input** and **Channels**. Choose one channel for a mono track or a pair for stereo. If you select more than two channels, AUdit keeps all the recorded channels and mixes them to stereo for playback.
3. For a hardware input, turn on **Monitor input** if you want to listen through AUdit. Use headphones to avoid feedback. Choose **Check Input**, speak or play and check the meter. Choose **Finish Input Check** to stop the check.
4. Choose **Start Recording**. AUdit arms the new track and shows its name while you record. Press **F9** again to finish. If you’ve hidden the transport, **Stop Recording** appears under the track name.
5. Press **Space** to play the take. **Command+Z** removes the take and its track together.

**Cancel** leaves the timeline empty. To prepare several tracks before you start, cancel and add the tracks first.

![Set Up Recording in an empty project, with input and channel choices for the first track.](images/first-recording.png)

### Record two microphones

For a two-person interview, record each microphone on its own mono track. You can adjust one speaker’s level or remove a cough without affecting the other speaker. Use **Transport → Set Up Recording…** to check every track in one sheet. You can also open it from the **Recording** menu beside the transport controls.

1. Plug in the interface and microphones. Open **AUdit → Settings… → General → New Documents**. Choose **Empty project** and **Project sample rate → 48000 Hz** before you create the project. In **Audio**, set **Monitor input** to your headphone output and channel pair. Set the **Playback** output. Use **Test Left** and **Test Right** to check both sides. With headphones connected, turn on **Allow live inputs on this output and channel pair** before you enable a track monitor. If you already hear the input through your interface, leave monitoring off in AUdit to avoid hearing it twice.
2. Choose **File → New → New Project**, then **Tracks → Mono Track** twice. On each track, open **Track Actions → Track Settings…**, enter a **Name** and choose **Done**. Name one “Host” and the other “Guest”.
3. Open **Transport → Set Up Recording…**. If no tracks are armed or AUdit can’t start a take, **Record…** or **F9** opens the same sheet. Select Host in **Tracks**. Choose your interface in **Input**, set **Channels** to **Mono 1** and turn on **Arm for recording**. To listen through AUdit, turn on **Monitor input**.

   ![Set Up Recording shows Host armed on input 1 and Guest on input 2. Monitor input is on for Host.](images/project-recording.png)

4. Select Guest, choose the same interface, set **Channels** to **Mono 2** and arm the track. If both tracks use channel 1, you’ll record the host twice. Use the arrow keys to move through the track list. VoiceOver reads the name, input, channels and current settings.
5. Choose **Check Input** and allow microphone access if prompted. Speak into each microphone in turn. Watch **Recording level**, then choose **Finish Input Check**. If the signal clips, lower the gain on the interface. The track fader changes the mix after capture.
6. Open **Recording Options** for **Count-in**, **Tempo**, **Pre-roll**, the countdown, input warnings and [file splitting](#find-a-take-or-direct-storage-to-another-drive). These settings apply to this project. Four beats at 120 BPM give you two seconds. Pre-roll plays as much audio as there is before the start. For a transcript and take log, turn on **Live captions and history while recording** in **Settings → Editing → Analysis** and select the armed track to analyse.

   **Done** applies the track settings together. **Cancel** discards the track changes. **Start Recording** applies the changes and starts a take at the playhead. For a scheduled or triggered recording in a separate sound, choose **Quick Recording…** under **Recording Options**. This saves the track settings and opens [Quick Recording](#schedule-a-take-or-keep-the-start-of-a-word).

   To check the inputs separately in the editor, choose **Done**, then **Recording → Check Armed Inputs**. Read each track’s level or select the track and choose **Tools → Read Aloud → Read Channel Levels**. Choose **Finish Input Check** before moving the playhead.
7. If you chose **Done**, move the playhead to the start of the take. For an exact position, choose **Transport → Navigate → Go to Position…**. An empty project starts at frame zero. Click **Record Armed Tracks** or press **F9**. When the count-in ends, the status changes to **Recording**. AUdit records the tracks listed beside the transport. Selecting a track for editing has no effect on recording.
8. Click **Finish Recording** or press **F9** again. AUdit adds the clips to their tracks, marks the take and puts the playhead at its start. Disarm the tracks and play the take. Use **Solo** on each track in turn to check that it has its own microphone. Clear Solo to hear both. Choose **File → Save Project As…** to keep the tracks, routes and mix. Use **File → Export Audio…** with **Range → Entire project** to make a listening copy.
9. To use this setup again, enter a **Template name** under **General → New Documents**. Choose **Save Current Project as Template**. A project made from the template starts with the same routes and settings. Its tracks are empty and disarmed. Arm the inputs you need for the new take.

AUdit opens saved projects with the inputs disarmed. Check the routes and arm the tracks for your next take. In **Channels**, choose a mono input or a stereo pair. If the interface has three or more channels, **Multiple channels** also lets you set **First channel** and **Channel count**. **Refresh Inputs** updates the device list. You can also set an individual track’s **Input**, **First channel**, **Channel count**, **Arm for recording** and **Monitor input** in **Track Settings…**.

![Track Settings for Host, armed to record the first channel of the studio interface.](images/track-inspector.png)

### Check which tracks will record

Read **Recording path** beside the transport or above **Start Recording** in **Set Up Recording**. If the names won’t fit, open **Recording path** for the full list. VoiceOver reads the names on the button, even with help tags off. Press **Escape** to return to it.

If Guest’s input disappears, AUdit normally waits for you to reconnect it, choose another input or disarm Guest. To carry on with Host alone, turn on **Skip unavailable inputs on armed tracks** in **Recording** settings. The sheet marks Guest **Will skip**. A warning triangle replaces the red recording symbol on Guest’s track. **Read Track**, **Track Status** and the mixer also identify the tracks AUdit will skip. In the editor, **Record Available Tracks** or **F9** records Host and leaves Guest armed. Check the list before the next take. Guest will record again once the input returns.

![Set Up Recording shows that Host will record and Guest will be skipped because the selected channel is unavailable.](images/project-recording-skip.png)

**Check Armed Inputs** and **Record New Take** use the same list. If a connection or input role changes as AUdit starts, the take won’t start with a different set of inputs. Check **Set Up Recording** and try again.

### Record takes and assemble a performance

1. Choose an input and arm each track you want to record. Put the playhead at the start of the passage. Press **Shift+F9** or choose **Transport → Record New Take**. Press **F8** to finish. The playhead returns to the start you chose. Press **Shift+F9** again for another pass.
2. AUdit keeps each pass on a muted track called a take lane. On an empty recording track you hear the first pass. If the track already contained audio, **Original** keeps a copy. The recording track holds the performance you assemble, called the comp. You can rename, trim or remove take lanes like other tracks.
3. Select just the comp track or one of its lanes. Mark the phrase to replace and press **Command+Shift+T** or choose **Transport → Takes and Comping…**. The comp and all the takes share a time scale. The outlined box marks the passage.
4. Choose a take with the arrow keys. With VoiceOver, interact with **Take lanes** to hear each name and its frame boundaries. Set **Start frame** and **Finish frame** for a precise edit, or choose **Whole Take**. The finish is the first frame left out. To use a take it must cover the whole passage without a gap. You can still compare shorter takes. The missing ends play as silence.
5. Choose **Play Take** to hear that recording, **Play Current** to hear the existing performance or **Play Comp** to hear the proposed replacement with a little audio on either side. Turn on **In mix** to hear the other tracks or **Loop** to repeat the comparison. **Stop** ends playback.
6. **Crossfade (ms)** starts at 10. Enter a length from 0 to 5,000. A value of 0 gives a straight cut. AUdit shortens each overlap to fit the available audio and lists the actual join lengths in frames. A zero means there’s no overlap at that end.
7. For a pass with several inputs, leave **Linked microphones** on to use the same passage across those tracks. Every destination must be unlocked. Turn it off to change just the selected comp.
8. Choose **Use Passage** to commit the edit. **Undo Passage** reverses the last choice while it is still the latest edit. Pick the next passage or choose **Done**. **Edit → Undo** reverses one choice at a time. Save the project to keep the lanes. A mix export includes any lanes you unmute.

**Previous Take** and **Next Take** play the same marked time with the lead-in and lead-out from **Take joins**. Hold **Hold to Compare**, or focus it and hold Space, to hear the selected take. Release to hear the current comp over the same time. Press H or activate the button with VoiceOver to switch between them without holding a key. Listening leaves the comp unchanged.

The comp reports the source at the start of the passage and the next join and fade length. A stripe marks each part of a take that the comp uses. **Unused** means the comp currently uses none of that lane. Its audio may still be needed elsewhere.

![The comp above four take lanes with the same passage outlined across all five rows. The frame fields, crossfade length and listening controls are below.](images/take-lanes.png)

[Take comparison keys](#keys-in-takes-and-comping) work outside the number fields. Press Escape to close the window. This keeps passages you’ve already used.

### Add an overdub or record a remote guest

- **Record a stereo instrument.** Add a **Stereo Track** and select a pair of inputs. For inputs 3 and 4, set **First channel** to **3** and **Channel count** to **2**. Arm the track and check both channels.

- **Overdub a backing track.** Choose **File → Import → Import and Create…** to bring in the backing audio. Add a track and arm only that track. Set the playhead at your entrance. Use pre-roll to hear the lead-in, then record. Overlapping clips on one track play together. Record each take on a separate track if you want to solo them individually.
- **Record a guitar through an effect.** Choose the hardware input, arm the guitar track and turn on monitoring. Add the processor in **Track Effects…**. Use headphones or an isolated output. During **Check Armed Inputs**, choose **Recording → [track and plug-in name] → Open Live Editor…** or **Live Parameters…**. Hear your changes as you make them. The take keeps the dry input. The project uses those settings when you play the take. If you hear two copies of the signal, turn off software monitoring when using direct monitoring on your interface.
- **Record a microphone and a call separately.** Give the mic its own hardware-input track. Start sound in the call app. Choose **Recording → Refresh Inputs** and pick that app as the source for a second track. Pick **Mac audio** to capture all Mac sound. Arm and check both tracks. Grant system-audio access if macOS asks. Hardware inputs support software monitoring. Check that the guest’s feed is separate before recording the interview.
- **Record from two interfaces.** Choose the device and channels for each track in **Track Settings…**. AUdit looks for a sample rate both devices support, corrects drift between their clocks and requests the previous rates when you stop. If the rates conflict, check each device and close any other app using it. After reconnecting a device, choose **Recording → Refresh Inputs** and check each track’s source.
- **Align repeatable interface latency.** Compare a recorded click with the same click on the timeline. To move a late take earlier, use a positive [input timing correction](#set-listening-destinations-and-input-timing). Use a negative value for an early take. Check the result with another pass.

### Diagnose a recording

- **Follow the lead-in without sound.** Leave **Show recording countdown** on under **Settings → Recording → Before recording**. Read the beats or pre-roll time and wait for **Recording**. Expand **Input warnings** and turn on **Show live input warnings** to see problems during a take. Warnings work with captions off.
- **Find a warning after the take.** Choose **Recording Problems** in the waveform or project window. Select a row to read its input, channel and time in the take. **Go to Warning** moves the playhead to the inserted audio while that spot is in the edit. **Review Take…** opens the original event. Choose **Audition Event** to hear the affected input even if you’ve since edited that passage. For older takes, open **Recording History…** in the recoverable takes window.

  ![Recording Problems showing a full-scale input warning and the Go to Warning button.](images/recording-problems.png)

- **Record is unavailable.** Open a project with at least one track and finish any running edit. If **Start Recording** is unavailable, check that each armed track has an input. Clear **Lock editing** in **Track Settings…** before arming a locked track.
- **The application is absent from Input.** Play audio in that app and use **Refresh Inputs**. The list shows apps that are making sound. If a saved route says **Unavailable input**, reconnect the device or choose another one.
- **The input meter moves but the headphones are silent.** Check the monitoring device and channel pair in Settings. Check **Monitor input**, mute, solo, track gain and master gain. Restore or bypass any missing effect on that path. An output dropout can cut the sound in your headphones while the take keeps recording. Stop and listen to the take to check it.
- **The headphones work but the captured level is wrong.** Watch the input meter. Check the preamp and the selected first channel. Playback volume, pan, depth, monitoring effects and master gain affect what you hear. The raw take keeps the input level.
- **A take appears missing.** Check the playhead and solo state. Choose **Recording → Show Recorded Takes** for the recovery folder. To hear and restore inputs, open **Settings → General → Recovery → Review Recoverable Takes…**. A take that stops early can still have sound. If you recorded to a different drive, reconnect it and check **Recording folder**.

## Edit clips and mix a project

Click a track lane to move the playhead, or drag across the lane to mark a passage. Shift-click to move the nearer bracket. Double-click a clip to select its range. Right-click or Control-click the lane for actions such as **Split at Playhead**.

Drag along the ruler to move the playhead without changing your selection or edit target. To hear the audio as you drag, turn on **View → Scrub Audio with the Ruler**. Release the pointer to stop at the new position. Scrubbing is off by default in each project window.

Scroll sideways with two fingers to pan, or pinch to zoom around the pointer. The **Visible timeline position** slider appears under the lanes when you zoom in. Move it with the mouse or keyboard to pan without moving the playhead or brackets. **View → Zoom → Previous Zoom** takes you back to the view before a pan or pinch.

Use the **Tracks** menu for track and clip commands and **File → Import** to add audio. Choose **View → Mixer** to adjust the mix. Open **Track Actions** to select, mute, solo or rename a track, change its input or open its settings and effects.

If a track has no input or its device is unavailable, choose **Set Up Input…** in the track header (the microphone with a plus sign) or in **Track Actions**. The recording sheet opens on that track. Choose **Input** and **Channels**, then **Done**. The header now offers **Arm for recording**. You can also arm the track in the sheet.

If two tracks have the same name, use their track numbers to tell them apart. VoiceOver includes the number in the control names. The numbers follow the order of the whole project, even when a folder is closed.

![Two tracks of FM music with clips arranged against the same time ruler and a selection on the FM keys track.](images/timeline.png)

### Find your place and keep an inspector open

Choose **View → Project Overview** to see all the tracks on one time scale. The outline is the part you can see in the timeline. The orange band marks the time selection. A selected clip is orange and the vertical line marks the playhead.

- Click or drag in the overview to centre the timeline there. The playhead and brackets stay put.
- Use **Show Playhead**, **Show Selection** or **Show Selected Clip** to bring an offscreen target into view. With VoiceOver, open the **Overview controls** group and adjust **Project overview** to scroll half a view at a time.
- Choose **View → Inspector** and select **Follow Selection**. **Pin Item** keeps the selected track, group or clip in view as you work elsewhere. **Pin Track** keeps a clip’s track in view. If you remove a pinned item, choose **Unpin Item** to follow the selection again.
- Edit the track name, **Colour**, **Gain (dB)** and **Pan (%)**. Use −100 for left, 0 for centre or 100 for right. Choose an **Input**, **First channel** and **Channels**, then set **Output** to Master or an available bus. A return track feeds the master. **Track Effects…** opens the insert chain.
- Select several tracks to see their common settings. **Mixed** means the values differ. Changing a shared property applies it to every selected track, including hidden ones. Unlock all of them first. One Undo restores their previous values.
- For a clip, edit its position, gain, source start and finish, fade lengths and curves. The finish frame is excluded. **Overlap** sets what happens when you move the clip. Moving it respects linked tracks and their locks.
- **Show in Timeline** selects the item. **Back to Editor** moves focus without changing the selection. Use **Move to Window** for a separate inspector or **Dock Inspector** to put it back.

![The project overview above two tracks and a pinned inspector showing clip and source frames.](images/project-inspector.png)

![A pinned clip in the compact inspector below the project. The Inspector button opens its details.](images/project-inspector-compact.png)

### Set track properties

- Open **Track Settings…** to set the name, **Mute**, **Solo**, **Lock editing**, **Gain (dB)** (−96 to +24), **Pan**, **Depth**, **Track Effects…**, recording source and clips. **Centre** resets pan. **Near** resets depth. If the input now has fewer channels, choose a valid **First channel** and **Channel count** or disarm the track. **Refresh Inputs** checks the device again and keeps the saved channel choices. Choose **Done** to apply the settings or **Cancel** to discard the pending fields. Opening the sheet and choosing **Done** without changing a field leaves the undo history alone. **Remove Track** removes an unlocked track. **Edit → Undo** reverses a committed track edit.
- To rename one unlocked track, select it and choose **Tracks → Rename Track…**. Enter a **Track name** and choose **Rename**.
- **Mute or Unmute Selected Tracks**, **Solo or Unsolo Selected Tracks**, and **Arm or Disarm Selected Tracks** act on the selected group. Mute takes tracks out of the mix. Solo plays just the solo tracks. Arming sets which tracks record. Before arming a group, choose a working input for each track. You can disarm the group even if an input disconnects. **Lock editing** protects clips. You can still select the track and read its clip bounds.

### Compare channels in the mixer

Choose **View → Mixer** (**Command+Shift+M**) or click **Mixer** in the project toolbar. Scroll sideways through the tracks. The master stays on the right. Choose **Mixer Display** to adjust **Strip Width** from 144 to 280 points. Strips start at 168 points and narrow if necessary to fit a track and the master.

1. Click a track name or choose a track in **Go to Strip** to direct mixer shortcuts to it. **Previous Strip** and **Next Strip** move one track at a time. For larger jumps, assign shortcuts to **Previous Bank** and **Next Bank**. Browsing leaves the timeline selection and closed folders alone.
2. Use **M** to mute the track, **S** to solo it or **Arm** to prepare it for recording. If you see **Set Up Input…** (**Input…** on a narrow strip), choose a source and channels first. These controls affect just that track. Drag **Pan (%)** from −100 (left) to 100 (right). Drag the vertical **Gain (dB)** fader from −96 to +24. You can also type a value in either field and press Return.
3. To work on this track in the timeline, choose **Select in Timeline**. AUdit opens its folder if necessary, scrolls the track into view and selects it. This clears any clip selection and keeps the marked time range. Choose **Back to Editor** to put keyboard focus in that lane. Browsing other strips alone leaves the editor where you last worked.

![Four mixer strips with pan above the gain faders and the master on the right.](images/mixer.png)

Expand **Details** on a track to check its input, output, sends and inserts. Choose **Routing and Sends…** to change the output or send level. **Track Settings…** opens the other settings for that track. Choose **Inserts…** on a track or the master to edit its effects. The faders, gain fields and **Details** fit at the minimum window height. Scroll down for the expanded controls.

During playback the track meter shows the level after gain. During an input check or recording it shows the input level. Click a meter to clear its held peak. Clearing an input peak leaves the playback peak intact. Click either master meter to clear that channel or choose **Reset Both Holds** from its shortcut menu. **CLIP** marks a current overload and **HELD** a previous one.

![Mixer Display with the strip width set to 144 points and Details open on the first track.](images/mixer-details.png)

With VoiceOver, interact with **Mixer navigation** to choose a track. In **Tracks**, move between strips to hear each track’s name, gain, pan and state. Interact with a strip to reach **Focus strip**, **Track controls**, the pan and gain fields, the meter and **Details**. If a strip is offscreen, activate **Focus strip** to bring its controls into view.

Mixer buttons and fields include the channel name in the VoiceOver rotor. Tracks with the same name use their track numbers. To make a small adjustment, open the Actions menu on a pan or gain field and choose **Increment** or **Decrement**. Each step changes pan by 0.1 percentage point or gain by 0.1 dB.

Read the meter for the current and held levels. Its Actions menu offers **Reset Track Hold**. On the master, interact with **Meters after master gain** for separate left and right readings and the **Reset Channel Hold** and **Reset Both Holds** actions.

### Automate a mix and share an effects return

Select one unlocked track and choose **Tracks → Mix Automation…**. Automation points change a setting at specific sample frames on the project timeline. Changes remain a draft until you click **Apply**. Save the project to keep the automation with the track.

1. Choose a **Parameter**. **Gain trim (dB)** adjusts track gain by −96 to +24 dB. **Pan** sets an absolute position from −1 (left) to 1 (right). **Track effects (%)** blends the dry signal (0%) with the output of the entire insert chain (100%). **Send trim (dB)** adjusts every send on the track by −96 to +24 dB. Turn on **Bypass lane** to hear the fixed setting instead.
2. Enter a **Frame** and **Value**. Choose **Ramp to next point**. **Linear** changes at a constant rate, **Smooth** eases into and out of a change, and **Hold** keeps the value up to the next point. Choose **Write Point** to insert or update that frame. Before the first point and after the last, the lane holds the nearest value.
3. Use **Previous Point** and **Next Point** to load and hear the frame, value and shape. Use **Earlier by One Frame** or **Later by One Frame** to move without replacing a neighbour. **Remove Point** deletes the point at the entered frame. **Read Current Value** speaks the interpolated value.
4. To lower music under speech, mark the speech on the timeline, select the music track and open **Mix Automation…**. Choose **Gain trim (dB)** and enter a negative **Value**. Try the default of −6 dB. **Ramp frames** defaults to a tenth of a second. Choose **Duck Selection** or **Duck Named Ranges**. This replaces points within the ramps. If adjacent ramps overlap, the music stays low between passages.
5. Click **Play Draft** to listen from the selection or playhead. During playback, **Write Point** and **Read Current Value** use the current playback position. Click **Stop**, then play the draft again to hear the new points. Choose **Apply** to keep all changes or **Cancel** to discard them. One **Undo** reverses the entire edit.

![Mix Automation with a gain point at frame 1, one-frame movement controls and separate output and send controls.](images/mix-automation.png)

#### Route several tracks through a group

Add a track and name it “Dialogue”. On each microphone track, open **Mix Automation…**, change **Output** from **Master** to **Dialogue** and click **Apply**. Each microphone’s level and pan affect the signal that reaches Dialogue. Use the effects, level and pan on Dialogue to adjust the whole group. A track that receives audio from other tracks feeds the master directly to prevent loops.

#### Share a reverb between tracks

Add a separate track for the reverb. Set the effect to 100% wet so the return carries only the reverb. For each source, choose that track under **Send destination**. Set **Send level (dB)** between −96 and +24 dB (the default is −12 dB), then choose **Set Send** and **Apply**.

A send adds a copy of the signal and leaves the main output connected. You can add more sends, each with a different destination from the main output and the other sends. Select a send to check its saved level or choose **Remove Send** to disconnect it.

Playback and mix export process each receiving track once. When you export an individual track as a stem, it passes through its own routes without including unrelated clips on the returns. A shared compressor can react differently to the full mix, so summing separate stems may sound different from exporting the mix.

### Draw automation beside the audio

Focus a track and choose **View → Automation Lane**, or choose **Track Actions → Show Automation Lane**. Open several lanes to compare their timing. The graph follows the time ruler. Its readout gives the value at the playhead, the ramp and the number of selected points.

- Choose **Automation Parameter** and click in the graph to add a point. Drag to move it. Shift-click points to add or remove them from the selection, or choose **Select All Points**. You can also hold Shift while using **Previous Point** and **Next Point** to extend the selection.
- Use the left and right arrows in the lane to move the selected points by one frame. The up and down arrows change gain and send trim by 0.1 dB, pan by 0.01 or effects blend by one percentage point. The points must stay within the project and cannot cross a neighbour.
- Choose **Mix Automation** in the lane to edit the selected point numerically. Pick another frame in **Points** if needed. **Apply** returns the selection to the graph. Use **Remove Points** in the lane to delete the selected points.
- Each change in the graph takes effect when you release the pointer. **Edit → Undo** reverses it. A locked track can show a lane but cannot be edited. **Collapse Lane** hides the graph and keeps the automation.

![Two selected gain points below the FM keys waveform and the project time ruler.](images/track-automation.png)

### Split, move and adjust clips

- Put the playhead where you want the cut. Choose **Tracks → Clips → Split at Playhead** to split clips on the edit-target tracks. From a focused lane, press **Command+K** or use its context menu. If that lane is outside the selection, the lane command splits just that track and keeps your track selection. Split at both ends to edit part of a clip on its own.
- Click a clip on an unlocked track to see trim handles along the bottom and fade diamonds along the top. When the clip is too narrow for its name, drag the small horizontal arrow at the top to move it. Drag the left trim handle to trim or bring back source audio while keeping the rest of the clip in place. The right trim handle keeps the start in place. Drag a fade diamond inward for a longer fade or outward for a shorter one. Check the outline and frame value before you let go. Press Escape to cancel, or use Undo after letting go. Locked tracks hide these handles.
- Pause or stop playback, then drag the clip by its name to move it. The guide shows the new start frame and any point it snaps to. Either edge can snap to another clip, a marker, the playhead or a bracket. Hold Option while dragging to turn off snapping, and release it to snap again. Drag into another compatible, unlocked lane to move the clip to that track. The outline shows the destination and the label gives the change in frames. Shading marks overlaps and gaps. If a linked track is locked, the move is blocked. Hold the pointer at either edge to scroll. Press Escape to cancel the drag, or use Undo after letting go.
- To move a clip to another track at the same time, use **Tracks → Clips → Move Clip to Track…**. To line it up by keyboard, select the clip, seek to the target with Go to Position or a seek command, then choose **Tracks → Clips → Align Clip Start to Playhead**. The playhead and brackets stay in place.
- To set exact values, focus an unlocked lane and seek inside the clip. Choose **Tracks → Clips → Clip Settings…** from the menu bar or **Clip Settings…** from the lane’s context menu or VoiceOver actions. You can also choose a row in **Track Settings… → Clips**. The sheet opens with **Gain (dB)** selected. Press Tab to move to **Timeline start (frames)**.

  **Timeline start (frames)** counts from the start of the project. Source positions count from the start of the recording. The finish is excluded. Type frames, a time such as 0:12.5, seconds such as 12.5s, or an offset from the original field value. The project start also accepts programme timecode when set. Open **Converted positions** to check the proposed start, source range and fades.

  ![Clip Settings for Intro and melody with gain, timeline and source positions, and fades.](images/clip-inspector.png)

- In **Clip Settings**, use **Timeline start (frames)** to move the clip. Set **Source start (frames)** and **Source finish (frames)** to trim the source. The source range starts at frame zero or later and needs at least one frame. **Fade in (frames)** and **Fade out (frames)** set the fades at the edges. At 48 kHz, 480 frames is 10 ms.

  Use **Gain (dB)** to change the level from −96 to +24 dB before the track effects and fader. Set it to 0 to keep the source level. Other clips that use the same source keep their own settings. Click **Apply** to keep all the changes or **Cancel** to close the sheet. **Edit → Undo** reverses the whole edit.
- To match the left trim handle from the keyboard, change **Source start (frames)** and **Timeline start (frames)** by the same number of frames. For the right trim handle, change **Source finish (frames)** alone. Use **Fade in (frames)** and **Fade out (frames)** for the fades. Assign keys to focus these fields in **Keyboard Shortcuts…**.

To keep microphones aligned, select their tracks and choose **Tracks → Link Track Moves** in the project window. Moving a clip also moves clips on the other linked tracks that overlap its original time. Choose **Unlink Track Moves** to remove the selected tracks from the group. Check the number of moving clips in the preview, including clips outside the view. Press Escape to cancel the whole move.

**Clip Settings… → When moving this clip** lets you mix overlaps, prevent a new or larger overlap, or move later clips by the same amount. With **Move later clips**, clips starting at or after the original finish follow the move on the source track and its linked tracks. **Fade in curve** and **Fade out curve** offer **Linear amplitude**, **Linear decibels** and **Equal power**. Set the lengths in frames above the curve menus.

![A clip snapped to the Verse marker with its new position, change in frames and gap to the next clip.](images/clip-snap-compact-light.png)

### Edit across tracks

Use **Copy**, **Cut**, **Paste** and **Delete Selection** on a group of selected tracks. With both channels targeted, copied clips keep their gain, fades and spacing. If you copy all tracks, the copy includes project markers in the range. This includes an end marker when the marked range reaches the project end.

Put the playhead at the paste point and select the destination tracks. Paste opens a gap on those tracks and maps the copied tracks in project order. AUdit adds tracks for extra lanes. Both projects need the same rate to paste clips between them. For a different rate, export the audio and use **Import and Create…** in the other project.

To cut a false start from several speakers in sync, mark the time. Choose **Tracks → All Tracks → Preview Cut in All Tracks** to hear the join. In that menu, choose **Cut in All Tracks** to copy and remove the range, or **Delete in All Tracks** to remove it. Turn on **Close gaps automatically** to bring later audio forward. Unlock any affected track before cutting. To remove a noise and keep its time slot, use **Edit → Replace → Selection with Silence**.

### Hear and adjust the master mix

In the project’s **Mix → Master Gain**, choose −12, −6, −3, 0, +3 or +6 dB. Choose 0 dB for unity gain. **Master Effects…** changes effects after the track mix. **Recheck Project Plug-ins** checks for missing effects. **Export Mix…** opens project export. The two master meters show left and right output. If either clips, use the track meters to find the source. Lower that gain and listen again.

## Combine two recordings with a crossfade

1. In the source waveform, select the incoming audio and choose **Edit → Copy**. In the destination waveform, select the passage it will meet. Both selections must be at least as long as the overlap you want.
2. Choose **Edit → Clipboard Operations → Crossfade Clipboard…**. Choose **Clipboard placement → After selection** to fade from the destination into the pasted audio. Choose **Before selection** to fade from the clipboard into the destination. Enter **Overlap in seconds** up to the shorter of the two durations. Enter zero to place the sounds end to end. Use the reset arrow to restore the starting overlap or the longest overlap that fits, whichever is shorter.

   ![Crossfade Clipboard sheet with After selection placement, a one-second overlap, an Equal power curve and a Preview button.](images/crossfade.png)

3. Under **Fade curve**, choose **Equal power** to keep the perceived level steady across many unrelated sounds. Choose **Equal gain** for a straight change in amplitude. Use **Preview** to hear the join and **Stop Preview** to stop. Choose **Apply** to keep it.

To soften a cut you have already made in a waveform, use **Edit → Selection → Blend at Bracket…**. The **Maximum overlap** readout gives the longest blend the two sides can support.

To set the timing and fades independently, import each recording onto a separate project track. Set the start and fades under **Track Settings… → Clips**, then adjust gain and pan as you listen. Save the project to keep those choices editable.

### Crossfade two project clips

1. Pause or stop with the playhead at the join. Select its unlocked track and choose **Both Channels**. Choose **Tracks → Clips → Crossfade at Cut…**, or use the lane’s context menu or VoiceOver actions. AUdit needs source audio beyond the two clip edges. A gap or an overlap with no clear pair of clips blocks the command.
2. Set **Duration** in **Milliseconds** or **Sample frames**. Check **Available duration**. The reset arrow restores the starting duration within those limits. Choose **Equal power** or **Equal gain** under **Curve**, then choose **Preview** to hear the join in the mix. The track has to be audible. Use **Stop Preview** to stop listening.
3. Choose **Apply** to keep the fade or **Cancel** to close the sheet. Later audio and other tracks stay in time. **Undo** restores the old join. Assign a key for the command in **Keyboard Shortcuts…**.

![Crossfade at Cut showing the duration, available range, curve and preview controls.](images/crossfade-cut.png)

You can also open **Crossfade at Cut…** from the crossed lines in a selected clip’s name strip. Choose **Both Channels**. At a join you can fade, click the handle for the usual length. Drag it away from the join to set the length. Press Escape to cancel a drag. Use **Preview**, **Apply** or **Cancel** in the sheet.

## Arrange multiple tracks

### Show track headers and resize lanes

In a project with several tracks, the left column puts each track’s controls beside its audio. To collapse or show it, choose **View → Show Track Headers** or click the sidebar button by the ruler. The selection checkbox and **Track Actions** menu stay visible when the column is collapsed.

Drag the grip below a lane to change its height. Use its context menu to target that track, or focus a lane and use **View → Zoom → Increase Track Height**, **Decrease Track Height** or **Reset Track Height**. With VoiceOver, adjust the **Height of** slider for that track.

With VoiceOver, move past the **Tracks** list to reach the transport, or interact with the list to browse its rows. Each track row has a group such as **FM keys track controls**, followed by the timeline and height slider. Press **VO+Space** on a timeline to move keyboard focus there. The edit target stays the same. Press **VO+Shift+Up Arrow** to leave the current group or the list.

### Check who will record and what Delete will change

Track numbers distinguish tracks with the same name. **Solo elsewhere** means that another track is soloed and this one is silent. Short or collapsed headers show **S–**. The speaker with a slash means the track itself is muted. Neither state removes the track from an edit.

Choose **Tracks → Track Status**. The inspector shows the selected, locked, hidden and armed tracks and those excluded from the mix. Check recording destinations and the effect of Delete, including any lock that prevents it.

Select a row and choose **Show in Timeline** to focus its lane without changing the edit target. **Select Only**, **Add to Selection** and **Remove from Selection** change the target. **Mute**, **Solo** and **Arm** act on the highlighted row. If the track has no usable input, choose **Set Up Input…**, pick the input and channels, then choose **Done**. Choose **Back to Editor** to return.

![Track Status identifies a hidden armed track and a locked guide alongside two tracks with the same name.](images/track-status.png)

### Choose which controls appear in track headers

1. Choose **View → Track Header Controls…**. You can also click the gear by the ruler or use **Track Actions → Track Header Controls…**.
2. Turn **Mute**, **Solo**, **Input setup and arm**, **Track Settings** or **Level meter** on or off. All five start on. In Project Settings these choices affect only the current project. A meter appears when it has a reading. **Settings → Appearance → Show level meter** also controls playback readings.
3. Choose **Done**. Use **Track Actions** to reach commands with hidden buttons. To hear track readings, select the tracks and choose **Tools → Read Aloud → Read Channel Levels**.

![Track Header Controls with five checkboxes for the inline track buttons and level meter.](images/track-header-controls.png)

### Add tracks and bring in audio

Choose **Tracks → Mono Track** or **Stereo Track** to add a track in the current window. If a sound is open, its edited audio becomes the first track at time zero. AUdit keeps its name, selection and playhead. The track list and headers show up when you have two tracks. Undo the first track addition to go back to the waveform.

With playback and recording stopped, drag a file from Finder onto an unlocked lane. Check the file, track and insertion time in the drop preview. Release to import, or drag out of the lane to cancel. In an empty project, drop a file in the editor to make the first track. For keyboard import, select a track, seek to the target and choose **File → Import → Import Audio into Track…**.

Under **File → Import**, choose **Import and Create…** to put each file on a new track at the playhead. A single file fills an empty waveform. To replace an entire track from the start, select the destination track and choose **Import and Replace…**. The track retains its name, mixer settings and effects. Undo reverses either kind of import.

### Find clips and choose edit targets

Select the checkbox beside a track’s name to include it in the edit. Clear it to leave the track out. Shift-click to select a range of visible tracks. To keep just one, choose **Select Only This Track** in its **Track Actions** menu. With VoiceOver, press **VO+Space** on the **Select** checkbox for the track. Changing one checkbox leaves the marked time and other tracks as they were.

Use **Selection → Track selection** below a multitrack timeline or **Tracks** in the menu bar. **Select Previous Track** and **Select Next Track** move focus and selection to the next lane with **Option+Up** or **Option+Down**. Add Shift for **Extend Track Selection Up** or **Extend Track Selection Down**. In a focused lane, press **Option+Space** for **Toggle Focused Track Selection**. Choose **Select Only Focused Track** to target just that lane. If you remove the focused track, focus moves to the next visible track or, at the end, the previous one. Other selected tracks stay selected. Removing the last track brings you back to **Import Audio…**.

Mark time in a selected lane to keep the group. **Command+A** selects the full duration. **Select All Tracks** also selects tracks in collapsed folders. Choose **Tools → Read Aloud → Read Edit Target** to read the tracks, channels and time they cover. In **Settings → Editing**, use **Select all tracks when opening a project** to set the starting selection for future windows.

To set a key, open **AUdit → Keyboard Shortcuts…**. Search by name for a track, clip, folder or height command. To move to the list without changing the edit target, assign a key to **Multitrack › Tracks — Focus**. A key used while a context menu is open acts on the row that opened it. Turn on **Settings → Accessibility → Show help tags** to read action descriptions. With VoiceOver, press **VO+Shift+H** for the help tag on the current item.

Choose **Tracks → Clips → Clips & Markers…**. Type a name, track, folder or status in **Search Clips & Markers**. Set **Show** to clips, markers or both. VoiceOver can also browse the **Clips** and **Markers** rotors when you turn them on in **Settings → General → New Documents**. Browsing keeps the playhead, brackets and track target in place.

![Clips & Markers browser beside the timeline, with a search field and a list of FM project clips.](images/timeline-browser.png)

Select a row and click **Go to Start** to seek, or **Audition** to play the clip or marker. **Select Clip Range** targets that clip’s track and sets both brackets. Use **Clip Settings…** to edit the row’s clip when its track is unlocked. Click **Stop Audition** to stop and **Close Browser** to return to editing.

In **Tracks → Clips**, choose **Next Clip** or **Previous Clip** to find starts on the focused track. Repeat the command at a shared start to visit each clip in track order. You can browse a locked track and keep the brackets. **Read Clip at Playhead** gives the track name and the bounds of each clip there. In a gap it reads the gap’s bounds. An empty lane has one gap that lasts for the full duration. At the end it reads the last frame position.

**Select Clip Range** sets the brackets to the browsed clip at the playhead, or the frontmost clip there. **Clip Settings…** opens the same clip on an unlocked track and keeps the brackets. Assign keys to these commands in **Keyboard Shortcuts…**.

### Cut speech while keeping the music in time

1. Put speech and music on separate tracks. Select Speech and mark a phrase. Use **Transport → Preview Cut** or press **Option+P**. You can also find **Preview Cut** in the track menu or its VoiceOver actions.
2. Listen to the join over the music. The transport shows **Previewing cut** and the editing playhead stays in place. Short caps on the brackets point into the range. Press Space or choose **Stop** to stop. Changing a bracket, track or channel target also stops it.
3. Press Delete to make the cut. **Close gaps automatically** brings the rest of the speech forward. The music keeps its timing. Turn that setting off to leave a gap of the same length while other tracks play through it.
4. To cut the time from the whole programme, choose **Tracks → All Tracks → Preview Cut in All Tracks** first. It includes every channel and keeps your tracks, brackets and undo history. Choose **Tracks → All Tracks → Delete in All Tracks** to make that deletion in one step and keep your track selection. You can assign both preview commands in **AUdit → Keyboard Shortcuts…**.

Unlock the affected tracks before previewing or applying a cut. Choose **Both Channels** to change the timing of a track. With one channel selected, you can apply effects, copy audio or replace it with silence.

### Move audio, convert channels and organise folders

In **Tracks**, choose **Move Selection to New Track and Leave Silence**. The passage plays at the same time on a new track below the original, where a gap remains. **Move Selection to New Track and Close Gap** moves later clips on the original track earlier to fill the gap. The moved passage and the other tracks keep their timing, so some clips may play together. Use Undo to put the passage back.

**Split Channels into Two Mono Tracks** creates separate left and right tracks and pans them to their respective sides. **Split Channels into Two Stereo Tracks** places each channel on its own stereo track and leaves the opposite side silent.

Splitting a project track renders its automated gain, pan and effects into the audio. The new tracks keep the group output, sends and send automation. To split a receiving bus, redirect its inputs first in **Mix Automation…**.

**Mix Stereo to Mono…** averages the left and right channels. Preview the result to check for cancellation. **Make Stereo from Mono** copies the mono signal to both sides. Both conversions also work in the waveform editor.

Use **Tracks → Folders → Move to New Folder…** to group selected tracks. **Move Tracks to Folder…** moves them into an existing folder or **Outside Folders**. Click a folder name to open or close it. VoiceOver reads its name, state and track count. Use **Folder Actions**, called **Actions for** followed by the folder name in VoiceOver. It offers **New Subfolder…**, **Rename Folder…**, **Move Folder…** and **Select Tracks in Folder**. Folder selection includes tracks in subfolders. Closing the folder keeps those tracks selected.

Use **Track Actions** to mute, solo or arm a track. Choose **Set Up Input…** first if the track has no available recording input. You can solo or arm more than one track at a time. Open **Track Settings…** from that menu or press **Command+Option+I** in a focused lane. Set the name, input, gain, pan and depth there. Track settings and mixer controls keep the marked passage.

Pan moves the sound from −100% on the left to +100% on the right. For a stereo track, it can move sound from either channel across the stereo field. Type a percentage or use the slider with the keyboard. Click **Centre** to reset pan. Depth goes from 0% near to 100% far. **Near (front)** leaves the sound dry. Moving towards **Far (back)** makes the direct sound quieter, narrower and less bright, and adds short reflections on both sides. Check the result on your speakers or headphones.

**Combine Selected Tracks** replaces the selected tracks with their mix. Include each bus and all the tracks feeding it in the selection. It keeps the sound of their current gain, position and effects, including effect tails. If mute or solo excludes a track, AUdit identifies it before the mix. Use **Restore Combined Tracks** to get the sources back, even after you save and reopen the project. If you have started using the combined track as a bus, redirect its inputs before restoring. The master chain acts once on the result.

Choose **File → Export Selected Tracks…**. The sheet opens with **Advanced Options** expanded and **Tracks** set to **Separate selected tracks**. Each file starts at project time zero so the files line up. Each includes the track’s gain, position and effects before the master stage, even if mute or solo excludes that track from playback.

Set **Channels** to **Match sound**. A mono track exports in mono if both sides match, or in stereo if positioning or effects make the sides differ. To send the audible selected tracks through the master together, choose **Mix selected tracks**.

## Start with a sound or project template

In **Settings → General → New Documents**, set the sample rate and channel count for new sounds, or set the rate for an empty project.

Open the project you want to reuse. In **Settings → General → New Documents**, enter a **Template name**. For a new template, choose **Save Current Project as Template** to keep the setup alone. This saves the sample rate, track order, channel layouts, folders, routes, levels and effects. Tracks start empty and unarmed. Takes, automation points, markers, captions and schedules stay in the original project.

Choose **Template Options…** before saving to include track colours, monitoring choices or settings sections. Uncheck **Keep input assignments** when the new setup will use different equipment. **Keep monitoring choices** is available only with input assignments. Check the sections you want, such as **Display**, **Files** for delivery rules or **Analysis**. These include inherited settings. **Analysis** also keeps the selected recipe. If you changed the controls after choosing it, the new project starts with your changes. **Reload** restores the saved recipe. **Setup Only** restores the defaults for this template. Choose **Done** to return.

![Template Options with input assignments, colours and three settings sections checked.](images/template-options.png)

Choose **Save Current Project as Template**. If you chose options or entered an existing name, review the input and plug-in requirements and the changes. Choose **Save Template** or **Replace Template**, or **Cancel** to leave the library alone. Updating a template does not change projects already made from it.

![A template review lists track changes and the settings to include.](images/template-review.png)

Pick the template under **Starting template** and choose **File → New → New Project**. Check the routes before arming. If an input is missing, choose another in **Track Settings**. The template cannot grant folder access or change your keyboard shortcuts.

![General → New Documents with New tracks and clips expanded.](images/settings-templates.png)

## Record hardware or Mac audio

### Insert a waveform take or record over a selection

Choose **Transport → Record…** or press **F9** in a sound. Select **Input** and **Channels**. Choose **Mono** for a single microphone or **Stereo** for a pair of adjacent channels. If you connected a device after opening the sheet, choose **Refresh Inputs**. AUdit waits for you to start a check or a take before it opens the input.

![Record Audio with Mac audio on stereo channels 1 and 2, the recording level and Start Recording.](images/record-audio.png)

Choose **Check Input** to watch **Recording level** without writing a take. Allow microphone or system audio access if asked. Choose **Finish Input Check** when you’re done, or **Start Recording** to start a take. For a hardware input, you can listen on headphones by turning on **Monitor input** under **Recording Options**. First [confirm the monitoring output](#set-listening-destinations-and-input-timing) in Settings.

Expand **Recording Options** to set **Count-in**, **Tempo** and **Pre-roll**. **Show countdown**, **Show live input warnings** and **Split take files** use the same defaults as [Recording settings](#recording). Changes to those defaults apply to later takes too. To schedule or trigger a separate recording, choose **Quick Recording…**. This closes the sheet without inserting audio.

![Recording Options with count-in, pre-roll, countdown, warnings and file splitting.](images/record-audio-options.png)

Choose **Recording path** to check the device, channels, sample rate, timing correction, monitoring output, recording folder and space reserve. **Refresh** checks again after you reconnect or change a device. This button also appears in Quick Recording, Dictation Input and a project with armed tracks. In a project it lists [which tracks will record](#check-which-tracks-will-record), with the time left or a warning about the input or destination. During a take it shows the time written.

![Recording path showing two input channels, hardware buffer, timing correction, space reserve and the name of the next take.](images/recording-path.png)

1. Choose **Start Recording**, then **Stop and Insert** when you finish. The take starts at the position of the playhead when you opened the sheet.
2. To record over a passage, mark it first. Choose **Transport → Record in Selection…** or press **Control+F9**. Check **Maximum duration** and choose **Start Recording**. After the take, click **Stop and Replace**. If you stop early, the rest of the range keeps its audio.
3. Click **Pause** or **Resume** to stop or start writing. You can also use **Transport → Pause or Resume Recording** (**Control+F7**). **Transport → Stop Recording** (**Control+F8**) ends the take. When live captions are on, click **Set Recording Marker** to add a marker to the take history.

If an interruption ends the take, check the warning below the waveform and listen to the inserted audio. If you were closing the document, it stays open so you can check the take before saving.

The input meter uses the recording input profile in **Level meters**. **No hold** means the meter has yet to receive its first reading or you’ve cleared all the input holds. A held level of −∞ means the input measured silence. For several inputs, the meter shows the highest remaining hold. Use Accessibility settings to choose announcements for recording, pause, resume, stop and clipping.

### Punch in a dictation correction

Choose **Transport → Record Dictation**. The first time, choose a source and channel. AUdit uses that input for subsequent takes. To change it, choose **Transport → Dictation Input…**.

While playing, use Record Dictation to stop playback and write over the sound at the point you heard. You can record past the marked range or the end of the file. AUdit changes just the selected channels.

Press Space or choose a playback control to end the take and listen. **Stop Recording** leaves the playhead at the end of the take. To make a correction, go back to the spot and use Record Dictation again. Each take is one undoable edit.

If you close the waveform or choose **Quit AUdit**, AUdit ends the take before the save prompt. If that fails, the waveform stays open with an error. Look for the raw take in **Review Recoverable Takes**. In **Settings → Recording → Waveform Record button**, you can set the button to use dictation. You can assign keys to Record Dictation and Dictation Input.

### Capture several inputs and monitor through effects

For one source, you can [record the first track](#record-the-first-track) directly in an empty project. For several sources, add one track per source and open **Transport → Set Up Recording…**. For each track, choose one or more channels from an interface, an app that’s playing audio, or the Mac mix. Turn on **Arm for recording** for each source you want to record. You can use more than one interface in the same take. Allow microphone or system audio access when macOS asks. Check [which tracks will record](#check-which-tracks-will-record) and choose **Start Recording**. Press **F9** to finish.

If you close the project window or quit during a take, AUdit finishes recording and adds the clips to their tracks before asking you to save. If you’ve already pressed Stop, AUdit waits for the take to finish. Cancel the save prompt to keep the project and take open. If AUdit can’t finish the take, it leaves the window open and shows an error. **Show Recorded Takes** opens the recording folder in Finder. The default is AUdit’s Recorded Takes folder in Application Support.

Turn on monitoring on a guitar track to hear its effects and record the dry input. Use headphones or an isolated output to avoid feedback. The device, buffer, route and effect delay all affect when you hear the sound.

The monitor mix follows track mute, solo, gain, pan, depth and each insert’s channels. Backing tracks and live inputs share the master gain and effects. While you check inputs or record, open a live effect editor from **Recording**. It changes the effect you hear. The project keeps those changes when you stop.

If your interfaces use different sample rates, AUdit chooses a common rate and compensates for drift between their clocks. When recording stops, AUdit asks each device to resume its original rate. A device in use by another app may keep its current rate.

If an interface skips or repeats a block of audio, AUdit stops the take at the break in the input clock. Choose **Recording → Show Recorded Takes** to find the audio recorded up to that point. Check the end of each track before recording the next take.

## Start a Quick Recording

To record a new sound, press **Command+Shift+R** or choose **Transport → Quick Recording → Quick Record**. You can also choose **Quick Record** from AUdit’s Dock menu. Allow microphone access if prompted. Recording starts as soon as the input is ready.

With no preset, AUdit uses the sound input selected in **System Settings → Sound** at the device’s current sample rate. A single input records in mono. With two or more inputs, AUdit records channels 1 and 2 as a stereo pair. This leaves your preferred waveform and dictation inputs unchanged.

![Quick Recording before you save a preset, with the Mac sound input and the Quick Record button.](images/quick-recording-first.png)

1. Open **Transport → Quick Recording → Quick Recording…** to check the input, elapsed time and peak level. If you use the menu bar item, choose **Open Recording** there. You can close the window or switch apps while you record.
2. Use **Pause Recording** and **Resume Recording** to leave a passage out. Choose **Set Recording Marker** to mark the last recorded frame.
3. Choose **Stop Recording**. AUdit opens the take in a new waveform with your markers in place. The original remains in **Recorded Takes**. To reopen it, choose **Open Latest Take** from the status menu, the Dock menu or **Transport → Quick Recording**. If AUdit reports a problem, choose **Recording Problems** in the Quick Recording window to review the latest take.

### Choose another input or sample rate

1. Choose **Transport → Quick Recording → Recording Presets…**. The **Recording Presets…** button in the recording window opens the same group, **Settings → Recording → Quick Recording and triggers**.
2. Choose **New Preset…** and fill in **Name**, **Input**, **First channel** and **Sample rate**. To record two adjacent inputs, turn on **Record stereo pair**. To see an app in the input list, first play sound in it. Choose **Create Preset**.
3. Choose the **Default Quick Record preset**. The keyboard command, Dock and status menu all use it. If that input is unavailable, reconnect it or select another preset. AUdit won’t switch to a different input during setup.

![Quick Recording and triggers in Recording settings, with the menu bar option and controls to create, edit and delete presets.](images/settings-recording.png)

Turn on **Show AUdit Recording in the menu bar** to start a take from another app. To rename, change or remove a preset, select it and choose **Edit Preset…** or **Delete Preset…**. Deleting a preset keeps its takes. With no presets left, the next Quick Record uses the Mac’s sound input again.

![Quick Recording set to the Interview preset with Ready status and the Open Latest Take and Quick Record buttons.](images/quick-recording.png)

Quitting AUdit finishes the active Quick Recording in the recording folder. After an interruption, check **Settings → General → Recovery → Review Recoverable Takes…** for any audio AUdit was able to save.

For a document take, **Open Recording** returns to its editor. Waveform and dictation takes offer Pause and Resume. Project takes offer Stop so they stay in time with the backing tracks. Document takes offer **Set Recording Marker** when they have live caption history.

To assign shortcuts to the recording controls, search for **Quick Recording** in **Keyboard Shortcuts…**.

### Schedule a take or keep the start of a word

First [choose a recording preset](#choose-another-input-or-sample-rate). Open **Transport → Quick Recording → Quick Recording…** and expand **Recording Options**. Use the button in this window to start a scheduled or triggered take. **Quick Record** in the Dock or a menu always starts immediately.

A preset can suggest **When I start writing** or **At input level**. When you create or edit it, turn on **Suggest a trigger and history** and set **Suggested trigger**, **Suggested threshold (dBFS)** for a level trigger, and **Suggested history (seconds)**. These use the same limits and starting values as the recording window. Choose **Load Trigger** there to use the suggestion. It never schedules a start or sets a stop time. **Quick Record** from the menu, Dock or a shortcut still starts immediately.

1. To divide the take, choose **Split take files** and set the [duration or file size](#find-a-take-or-direct-storage-to-another-drive). This choice applies to future recordings. Set **Write audio** to **Immediately** (the default), **When I start writing** or **At input level**. For a level trigger, set **Threshold in dBFS** between −96 and 0. The default is −36. Either channel of the selected stereo pair can trigger recording. Other inputs on the interface cannot.
2. For a manual or level trigger, set **Keep preceding seconds** from 0 to 10. The default is 2 seconds. Once the input opens, AUdit keeps this much recent audio in memory so you can capture the start of a word. If AUdit reports that the buffer would exceed 256 MB, reduce this setting.
3. To open the input later, turn on **Schedule input** and use **Start input** to choose a future date and time, to the nearest minute. Keep AUdit running and the Mac awake. Allow time for device setup and any permission prompts. If the event has a fixed start time, schedule the input early and use a trigger. AUdit can only retain sound it has already received.
4. To stop automatically, turn on **Limit take to seconds**. Set **Maximum seconds** between 0.01 and 604,800 (seven days). The default is 60. The limit includes audio retained before the trigger and excludes pauses. For a short take, AUdit shortens the retained audio to leave room for at least the triggering sample.
5. Click **Schedule**, **Arm Input** or **Quick Record**, depending on your settings. Check **Status**. **Scheduled** means the input will open at the chosen time. **Armed** means the input is open and waiting for **Write Now**. At **Waiting for level**, recording begins when the signal reaches the threshold or you choose **Write Now**. The peak meter works while the input is open.
6. When the status changes to **Recording**, AUdit is saving audio. Once triggered, recording continues through quiet passages. You can pause, resume or add a marker. **Stop Recording** discards the buffer if you stop before the trigger. After the trigger, it finishes the take. The next take defaults to immediate recording with no time limit.

![Quick Recording set to start at a chosen input level and stop after 60 seconds.](images/armed-recording.png)

If a value is outside its range, correct the field next to the warning. The start button becomes available once the settings are valid. To record without a time limit, turn off **Limit take to seconds**.

![Quick Recording shows the range of valid limits under a zero value. Quick Record is unavailable.](images/quick-recording-limit.png)

While you wait for a signal, check the input meter. Click **Write Now** to start recording before the sound reaches the threshold.

![Quick Recording waiting for a level trigger, with two seconds of preceding audio and Write Now above the input meter.](images/recording-waiting.png)

## Audio devices, recording defaults and recovery

### Set listening destinations and input timing

In **Settings → Audio**, choose where to listen to **Playback** and **Monitor input**. Pick a device and left and right channels for each, or follow the Mac’s output. Click **Test Left** and **Test Right** to check that you hear each side. The readout shows the device’s rate, buffer size and output delay when it reports them. Changing the hardware buffer affects other apps that use that device.

![Playback uses the Mac output while the requested device is disconnected. Monitor input needs confirmation for its own channel pair.](images/settings-devices.png)

For a project you’ll use on more than one Mac, open **Project Settings → Audio → Equipment roles**. In **Role**, choose **New role**, type a **Role name** such as “Host mic” and set **Use for** to **Input**, **Playback** or **Monitor input**. An input is mono unless you select **Stereo input**. Choose **Add Role**, then set **Device on this Mac** and **Input channel** or **Channel pair**. Use **Rename Role** to change the name. Before choosing **Remove Role**, reassign any routes that use it.

Choose an input role as the track’s **Input**, or select an output role under **Playback** or **Monitor input**. Map each role to the equipment on the second Mac. The project keeps the role names and channel counts. Each Mac keeps its own devices and channels.

For live monitoring, check the headphones with **Test Left** and **Test Right**, then select **Allow live inputs on this output and channel pair**. Only one output and channel pair is confirmed on this Mac at a time. If the monitoring output disappears, the dry input can still be recorded. The playback fallback never sends a live microphone to a replacement output.

Live VST3 effects buffer the input before you hear it. The extra delay depends on the output buffer size. If you monitor only one side of a stereo pair through a VST3 effect, AUdit delays the other side to keep them in step. The dry recording keeps its original timing.

In **AUdit Settings → Recording**, expand **Waveform recording** or **Dictation** to choose the input and channels. Collapse the row to see the current choice. **No preference** means you haven’t saved an input for that task.

To use another input for new tracks, turn on **Choose a separate input for new tracks**. Expand **New project tracks**, then choose **Input** and **Channels**. On an interface with at least three channels, choose **Multiple channels** to set **First channel** and **Channel count**. Turn on **Monitor hardware input on newly created tracks** if you want to hear the input through AUdit. These choices leave existing tracks alone.

![New project tracks set to four channels of the studio interface, starting at channel 2.](images/project-recording-channels.png)

![Recording settings with separate choices for waveform recording, dictation and monitoring.](images/settings-inputs.png)

Set count-in beats and tempo for clicks before a take, or pre-roll to hear the audio leading up to it. Both start off. AUdit prepares permissions, devices and monitoring before the cue. The cue ends and capture starts on the same clock. Stop during the lead-in to cancel the take.

To measure a timing correction, open **AUdit Settings → Recording → Input timing correction**. Choose the **Interface**, **Return channel** and its current **Recording sample rate**. Check the input and monitoring output shown. Use **Refresh Interfaces** after a change.

1. Turn off hardware monitoring. Connect the indicated output to the return input with a cable. Start with the output level low.
2. Choose **Run Loopback Test**. AUdit plays two short bursts. Use **Cancel Test** to stop. If the signal is too weak or clips, adjust the gain and repeat.
3. Check the offset in **Frames** or **Milliseconds**. You can also type a measured value. Choose **Save Correction**. Check another pass after changing an interface, channel, rate or buffer.

**Recording path** shows the applicable local correction plus the project offset. A positive sum moves recorded clips earlier. The raw take keeps all its channels and original timing.

### Find a take or direct storage to another drive

Choose the **Recording folder** in Recording or Files → Storage. Each take gets its own folder under **Recorded Takes**. In **Settings → Recording → Take names and file splitting**, set **Take name pattern** to a name such as `{track}-{date}-{counter}`. Check **Example** before you record. The counter starts at 001. AUdit advances it or adds a number to avoid replacing an earlier take.

To divide a long recording, choose **By duration** or **By file size** in **Split take files**. Keep all the CAF files and the route information together. Every track crosses a split at the same sample. Audition and restore treat the parts as one take. If a part is missing or unreadable, AUdit uses only the continuous audio before the break.

During recording, **Elapsed** includes waiting for a trigger and pauses. **Written** counts the saved audio, including any lead-in kept by a trigger. AUdit estimates the time to the disk reserve from the actual sample rate and the number of channels written, including unused hardware channels. A stop at the reserve keeps the audio already written.

Choose **Settings → General → Recovery → Review Recoverable Takes…**. Select a take to check its duration, number of parts, size, peak, overload warnings and last free space reading. A take that stopped early shows what AUdit kept. **Audition** plays the recording. **Reveal in Finder** shows its first file. Choose **Recording History…** to play individual events.

![Recording History with a quiet start, an overload on the guest microphone and an interrupted input. The selected warning is ready to audition.](images/take-events.png)

**Archive Take…** copies the take folder to a destination you choose and checks each file. An archived, completed take can expire under your retention settings. Before moving the local copy to the Trash, AUdit checks that the archive still matches the recording. If a part has changed, the completion record is damaged or the take was interrupted, AUdit keeps the local copy.

![An interrupted take with its written and elapsed times, remaining space and options to restore or archive it.](images/take-recovery.png)

Small edits stay in memory. When AUdit needs more room, it writes to the Mac’s temporary folder. To use another drive, open **Settings → Files → Storage → Scratch folder**, click **Choose…** and pick a folder. If you disconnect the drive, new work uses the Mac’s temporary folder until you reconnect it. Click **Reset** to restore the default.

Opening a large PCM file can require a working copy at the same sample width when the file and scratch folder are on different drives. Use **Recording folder** to choose where AUdit keeps recoverable takes.

### Restore a take to an editable timeline

1. Select a take and choose **Restore to Project…**. You can use audio from a take that stopped early if AUdit can read it. Choose a new or open project.
2. Listen to each input and choose a destination track, **New track** or **Skip input**. AUdit recognises tracks you’ve renamed.
3. Click **Restore**. AUdit applies the recorded timing offsets and converts the audio and frame positions to the project rate. If the take has no measured start time, AUdit uses the saved frame position. **Undo** reverses the entire restore. The raw take remains in its folder.

## Generate a tone

Open a waveform or choose **File → New → New Sound**. Put the playhead where the tone should start and choose the edit channels. **Tools → Generate → Tone…** inserts at the playhead even when a selection is marked. Set **Duration (seconds)** to a length from one frame to 24 hours. AUdit rounds to the nearest frame. To insert a tone of exactly the marked length, set **Insertion length** to **Selection when marked**. To fill a selection with a tone, choose **Edit → Replace → Selection with Tone…**. The sheet shows how many frames it will fill.

1. For a tuning tone, open **Tools → Generate → Tone…**. Set **Duration (seconds)** to 1 and **Waveform** to **Sine**. Set **Frequency sweep** to **None**, **Frequency (Hz)** to 440 and **Amplitude (dBFS)** to −12. Sine has one frequency. **Triangle** sounds brighter. **Square** has strong odd harmonics. **Sawtooth** has odd and even harmonics.

   ![Generate Tone set to the marked length with a 90-degree phase difference between channels.](images/tone.png)

2. For a **Pulse** wave, set **Pulse width (%)** above 0 and below 100. At 50%, the two halves of each cycle have equal duration. To build a tone from individual harmonics, choose **Custom harmonics**. Enter 1–128 **Harmonic weights** separated by spaces, starting with the fundamental. Zero omits a harmonic. In `1 0.5@90 0.25`, the second harmonic has half the weight of the fundamental and a 90° phase shift. The third has a quarter of its weight. AUdit omits harmonics at or above half the sample rate.
3. To sweep up or down, choose **Linear** for equal hertz per second or **Logarithmic** for equal ratios per second. Set **Start frequency (Hz)** and **End frequency (Hz)** above zero and below half the sample rate. Set the end lower than the start for a downward sweep.
4. Set **Amplitude (dBFS)** from −180 to 0. Open **Additional Options** and use **Starting phase (degrees)** to choose where in the cycle the tone begins. The target channels start in phase. For a different starting point on each channel, set **Channel signals** to **Phase offset**. Enter **Phase per channel (degrees)**. With a starting phase of 0 and an offset of 90, the first three selected channels start at 0, 90 and 180 degrees. Choose **Insert** or **Replace** and play the selected sound.

Choose **Preview** to hear the start of the tone. AUdit uses the preview length in **Settings → Effects**, up to 30 seconds. A sweep keeps the speed it will have in the full tone. When replacing audio, use **Play Original** to hear the same passage before the change. Use the reset arrow beside a control to restore its factory value.

**Insert** selects the tone and shifts later audio on the target channels. AUdit pads shorter channels with silence. **Replace** keeps the time of the audio that follows. **Cancel** closes the sheet. **Edit → Undo** reverses the edit. Set your defaults in **AUdit → Settings… → Effects → Generators → Tone**.

### Save and recall generator presets

Tone, Noise, Silence and Text to Speech each have a **Presets** menu. To save a sound, set the controls, type a **Preset name** and choose **Save Preset**. You can save more than one version by giving each a different name. To change a saved version, choose its name in **Presets**, adjust the controls, click **Save Preset** and confirm **Replace Preset**.

Choose a name in **Presets** to recall the settings. With keyboard navigation on, Tab to **Presets**, press Space, choose a name with the arrow keys and press Return. If the new sound has a lower sample rate, check the frequencies before previewing. **Presets → Starting Values** returns to the settings the sheet uses when it opens. Saving or recalling a preset leaves your generator defaults alone.

To delete a preset, choose it and click the minus button, **Remove Preset**. Confirm **Remove Preset**. In a project, choosing a preset marked **(Application)** saves a copy marked **(Project)**. Editing or removing that copy leaves the application preset intact.

## Generate noise

In a waveform, choose the channels you want to edit. To insert noise, move the playhead to the insertion point and choose **Tools → Generate → Noise…**. Set **Duration (seconds)** from one sample frame to 24 hours, or choose **Insertion length → Selection when marked** to match the marked length. To replace existing audio, select it and choose **Edit → Replace → Selection with Noise…**. The sheet shows the duration of the selection.

1. Choose a **Noise colour**. **White** has roughly equal power per hertz. **Pink** has roughly equal power per octave. **Brown** emphasises the bass. **Blue** and **Violet** emphasise high frequencies, with Violet the brighter of the two.

   ![Generate Noise set to the marked length with a repeatable seed and independent channels.](images/noise.png)

2. To set the shape by hand, pick **Custom spectrum**. Enter 2–128 **Spectrum points** in ascending order, such as `100@-12 1000@0`. Use a frequency above zero and no higher than half the sample rate. Set each gain from −100 to +30 dB. Open **Additional Options** to set **Low cutoff (Hz)** and **High cutoff (Hz)** for any colour. You can set the low edge to zero. A blank high edge uses half the sample rate.
3. Under **Source distribution**, choose uniform samples or a Gaussian source with more values near the middle. Set **Peak level (dBFS)** from −180 to 0. For two or more target channels, choose **Channel signals → Identical** to share one signal. Choose **Independent** to give each channel its own noise.
4. To generate the same noise again, enter a nonnegative whole number in **Random seed**. The field accepts 64-bit integers. Use that number with the same length, rate, channels and settings to repeat the sample, for example to compare two filters on the same noise. Leave it blank for a fresh sequence each time you open the sheet. **Preview** and the edit use the same seed. A short preview can differ in level because AUdit sets the peak over the audio it generates.
5. Use **Preview** to hear the start, up to the shorter of 30 seconds and the preview length in **Settings → Effects**. When replacing a selection, use **Play Original** to compare it. Choose **Insert** or **Replace** and play the selection to check it.

Use **Preset name** and **Save Preset** to keep the noise settings. A blank **Random seed** stays blank in the preset. Enter a seed before saving if you want the same samples next time. See [Save and recall generator presets](#save-and-recall-generator-presets).

An insert shifts only the target channels and pads shorter ones at the end. Use **Edit → Undo** to reverse the edit. Set your defaults in **AUdit → Settings… → Effects → Generators → Noise**.

## Insert silence

Move the playhead to the start of the pause. Choose **Tools → Generate → Insert Silence…**. Enter **Duration (seconds)**. The reset arrow restores one second. To match the length of the marked passage, choose **Insertion length → Selection when marked**. Click **Insert**. AUdit inserts silence on all channels and selects the new gap.

![Insert Silence at Playhead using the exact length of the marked passage.](images/insert-silence.png)

For a pause you use often, set **Insertion length** to **Duration**, enter the number of seconds, type a **Preset name** and choose **Save Preset**. Choose that name in **Presets** to use it again. Saving **Selection when marked** keeps the rule, so the pause matches the next selection you make.

![A quarter-second silence saved as Short pause, with the Presets menu, name field, Save Preset and Remove Preset.](images/generator-presets.png)

To mute a cough and keep its place, mark it and choose **Edit → Replace → Selection with Silence**. This keeps the duration and silences the target channels.

Set the starting duration in **AUdit → Settings… → Effects → Generators → Silence**. **Edit → Undo** removes an inserted pause.

## Generate text to speech

1. Open a waveform or choose **File → New → New Sound**. Move the playhead to where the speech should begin and select the channels. Choose **Tools → Generate → Text to Speech…**. Check the channels and insertion time in the sheet.
2. Type or paste into **Text to speak**, or choose **Open Text File…**. AUdit reads plain text, RTF, Word DOC or DOCX, HTML and Markdown. Check the words and edit them in the text field. With a draft in place, choose **Replace Text** to use the file or **Keep Current Text** to keep the draft. Press Command+Z in the text field to undo a replacement.

   ![Text to Speech sheet showing the script field, Open Text File, and controls for voice, speaking rate, pitch, intonation, volume and punctuation.](images/speech-generator.png)

3. Choose **Voice language** to narrow the list, then choose **Voice**. With **Any language**, **System default** lets macOS pick the voice. Named voices show their language and may say Enhanced or Premium. Open **Manage System Voices…** to get more. Siri voices appear if macOS shares them with the app. If you see **Selected voice unavailable**, choose a replacement under **Use on this Mac**. Choose **Preview** to hear it before inserting. The project retains the intended voice. AUdit uses it again when it’s installed. Choose **No replacement** to clear the local choice.

   ![An unavailable English voice with a replacement selected for this Mac.](images/speech-replacement.png)
4. Drag a slider or type a percentage for **Speaking rate** and **Volume**. Open **Additional Options** for **Pitch**, **Intonation** and the punctuation controls. Use a reset arrow to restore one value. The factory rate is halfway up the slider (50%). Pitch starts at 1.00× and ranges from 0.50× to 2.00×. Volume runs from silent (0%) to full level (100%). Under **Intonation**, **Natural** keeps the voice’s own inflection. **Rising phrase endings** lifts the pitch before a pause or at the end. **Falling phrase endings** lowers it there. AUdit bends the last part of each phrase and keeps the pauses. Use **Preview** to compare one sentence.
5. Choose **Punctuation**. **Speak none** passes the text to the voice as typed, so a comma can still cause a pause. **Speak all** reads the English names of punctuation marks, even within words or numbers. **Speak some** reads only the marks in your **Punctuation list**. For either spoken option, turn on **Use punctuation for phrasing** if you also want the voice to follow the punctuation when it pauses or changes pitch.
6. Choose **Preview** to hear the start. The default is 240 characters. Set **Preview length (characters)** in **AUdit → Settings… → Effects → Generators → Text to Speech** to change it. **Stop Preview** stops the sound. Click **Insert** to speak the whole script. Use **Stop Generating** to return to your draft. Some voices finish their current short phrase before you can use the generator again. When AUdit finishes, the sheet closes and the new speech is selected. Play it to check it, or use **Edit → Undo** to remove it.

AUdit adds speech at the playhead and keeps the marked audio. It converts the speech to the document rate and copies it to each target channel. If you target one side of a stereo file, later audio on that side moves. The other side keeps its time.

### Download a voice

Choose **Manage System Voices…** under **Voice** in the sheet or in **AUdit → Settings… → Effects → Generators → Text to Speech**. In **System Settings → Accessibility → Read & Speak**, click the **Info** button by **System voice**. Pick a language and select a voice to download. Click **Play** to hear a sample. If AUdit shows directions instead, click **Open System Settings** and follow that path.

When the download ends, go back to AUdit and choose the new voice in **Voice**. Your Mac can keep its usual voice while you use a different one for the script. [Apple’s guide to downloading voices](https://support.apple.com/en-gb/guide/mac-help/mchlp2290/mac)

### Choose which marks to speak

Type “Wait, listen” and choose **Speak all**. With **Use punctuation for phrasing** off, you hear “Wait comma listen” in one run. Turn it on to hear a pause after “Wait” before the voice says “comma”. A question mark can shape the question before the voice reads its name. AUdit names a comma or full stop between digits without a phrase break. The pause and pitch depend on the voice. Preview your line with the box off and on.

Choose **Speak some**, then **Punctuation Lists…**. The starting custom list says “comma”, “full stop” and “left bracket” for those marks. To read both brackets in `[intro]`, choose **Add Entry…**. Type `]` in **Punctuation** and “right bracket” in **Speak as**, then click **Add**. You can put up to sixteen marks in a row in one entry, such as `...` for “ellipsis”. AUdit uses the longest match.

Select a row in **Punctuation entries**. Choose **Edit Entry…** and **Save** to change it, or **Remove Entry** to remove it. Choose **Done** to use the list as it is. A list for one insert can stay unnamed.

To keep a list, fill in **Preset name** and click **Save New Preset**. Pick it from **Punctuation list** to load it. After an edit or name change, click **Update Preset**. To remove it, choose **Delete Preset…** and confirm with **Delete**. The entries stay in your custom list.

### Set defaults and work from the keyboard

To reuse a voice and its settings with another script, enter a **Preset name** and choose **Save Preset**. **Presets** offers the same voices and settings in Text to Speech and Speech Converter. The script stays in the text field. A preset keeps the intended voice and the punctuation rules you saved. If the original punctuation list changes or is missing, AUdit opens those rules as a custom list. See [Save and recall generator presets](#save-and-recall-generator-presets).

Open **AUdit → Settings… → Effects → Generators → Text to Speech** to set defaults for the voice, rate, pitch, intonation, volume and punctuation. **Use punctuation for phrasing** sets the start state for any list in a new script. **Punctuation Lists…** opens the same library in Settings and the generator.

Enter a positive whole number in **Preview length (characters)**. The next preview uses the new limit, even if the generator is already open. AUdit skips leading spaces and counts characters before expanding punctuation into words. **Insert** always uses the entire script.

With keyboard navigation on, use Tab and Shift+Tab to move between controls. Return adds a line in **Text to speak**. With VoiceOver, interact with the text area to edit or with the punctuation table to pick a row. The sliders read their values. To set a shortcut for the sheet, look up **Generate Text to Speech…** in **AUdit → Keyboard Shortcuts…**.

## Apply and compare effects

Select the passage and channels you want to change. In a project, select the tracks as well. Choose an effect from **Effects** and check **Apply to**. The sheet identifies the track used for measurements. When you apply the effect, AUdit uses the same settings on every eligible target.

If the effect is unavailable, check for an empty selection, a locked track or an incompatible channel count. A stereo effect needs a stereo target. In a project, **Copy Noise Profile** needs one selected track. **Playback Rate** and **Resample** apply to the whole waveform. If you selected only part of the file or some channels, choose **Select All and Continue**.

![Change Volume on two channels with the preview and Apply to Audio buttons below the gain control.](images/change-volume.png)

- Choose **Original** for the source or **Processed** for the result, then click **Preview**. You can switch while listening. By default, the new version continues at the same point. **Listening Options** (the headphones menu) changes this for the current window. The line below shows the version, source frames and listening gain. **Preparing** means the other version is still rendering. **Stop** cancels preparation and stops playback.
- **Measure A/B** compares duration, peak and RMS for each channel, plus integrated loudness when available. The readings reflect the preview range and context. Turn on **Match loudness** to compare the two versions at similar levels. Choose integrated loudness, RMS or sample peak in **Listening Options → Match by**. AUdit limits the listening gain if a sample would exceed full scale. This adjustment affects listening only. The measurements and applied effect retain their original levels.
- When you edit one side, use **Preview with other channels** to hear the rest at its source time, even during the tail. In a project, turn on **Preview with project mix** to hear the other tracks too.
- In **Settings → Effects**, choose the preview length (eight seconds by default), starting point (selection start, playhead or end) and loop settings. A preview may take longer to start if the effect analyses the whole selection, follows a curve, changes the duration or adds a tail.
- Open **Advanced** for less common settings, such as **Knee (dB)** on the compressor. The count shows how many of those values differ from their factory settings. Press Right Arrow on **Advanced** to expand it or Left Arrow to collapse it. An assigned shortcut to a control inside opens the group for you.
- Drag a slider or type a number. With VoiceOver, adjust the number field or type in it. **Reset** restores the factory values for the whole effect. Where a reset arrow appears beside a control, it restores just that value. If a number is incomplete or out of range, correct it or reset it before previewing or applying the effect. Sliders with a wide range use the same space for each frequency ratio. This gives you more room to set low frequencies. Use pop-ups and checkboxes to pick a mode and show its fields. **Apply to Audio** makes one undoable edit. **Cancel** closes the sheet. To stop a waveform render, use **Transport → Cancel Audio Processing** when available.
- Pick a saved setting in **Presets**. **Default**, where shown, loads the named factory preset. **Reset Parameters** restores starting values. Enter a **Preset name** and choose **Save Preset** (the arrow into a box) to store its values and curves. **Remove Preset** (the bin) removes one you saved. AUdit asks before replacing or removing a saved preset. In Settings, choose last applied values, factory values or a named preset as the start for each effect. A waveform toolbar effect button’s context menu can open a preset.

![Compressor with Advanced open, showing knee, detector, channel linking and the mix control.](images/compressor-options.png)

### Change Volume, Peak Normalise and Noise Reduction

**Change Volume…** raises or lowers all target samples by the same gain, from −60 to +24 dB. **Amplitude** shows the same change as a percentage. About −6.02 dB halves amplitude, +6.02 dB doubles it and 0 dB keeps it. After a boost, preview a loud passage and check the peaks.

**Peak Normalise…** shows the largest sample magnitude in **Highest sample peak**. Set **Peak target (dBFS)** from −36 to 0. Use −1 to leave 1 dB of sample headroom. Linked channels get the same gain and keep their balance. **Normalise each channel independently** brings each channel’s own peak to the target. Expand **Peak ranking by channel** to see each channel’s peak and its first peak time. Choose **Copy Time** or **Copy Maximum** beside a reading to copy the time or level as text. You can also Control-click the reading. A shortcut assigned to either button follows the channel, even if the ranking changes.

![Peak Normalise with the two channels ranked by level and separate buttons for copying the time and maximum.](images/peak-ranking.png)

For steady hiss, find a short passage of room tone with no speech. Select it and choose **Effects → Copy Noise Profile**. Now select the passage you want to clean and choose **Effects → Noise Reduction…**. AUdit estimates the noise at each frequency from the profile. You can also use audio copied from another waveform.

Set **Noise profile** to match the sound.

- **Clipboard** uses the sound you copied. The next copy takes its place.
- **Current spectrum** reads one window in the passage. Use **Analysis position in selection (%)** to place the window over noise alone.
- **Moving average** tracks changes in the background. Set **Averaging time (s)** from 0.01 to 10. A long time lags behind fast changes.
- **Custom shape** uses a curve of **Noise level (dBFS)**. Turn on **Limit spectral peaks to the shape** to cap peaks at that curve. You can type its points as described below.

Set **Noise profile scale (%)** from 0 to 400. Start low. Check that words stay clear. **FFT window (samples)** and **Window overlap** set the frequency detail and the time between measurements.

In subtraction modes, **Maximum attenuation (dB)** caps the cut per frequency. It ranges from 0 to 80 and starts at about 32 dB. **Spectral recovery (ms)** sets how fast the gain comes back when the cut eases. Set 0 to bring it back at once, or set up to 500 ms. Try a short recovery when the effect leaves brief tones in steady hiss.

By default, AUdit processes channels independently. Turn on **Link channel attenuation** to preserve their balance. In subtraction modes, AUdit uses the smallest reduction needed by any active channel at each frequency. When limiting spectral peaks, it uses the largest reduction so all channels stay within the curve.

Choose **Play Removed Noise** to check whether the effect takes out speech or music. Turn on **Output the removed noise** to write that sound with **Apply to Audio**. The other audition then reads **Play Reduced Audio**. Leave **Output the removed noise** off to keep the cleaned sound. While listening to the removed noise, choose **Preview** to return to the processed result at the same point.

### Edit curves and inspect measurements

Use the graph to add or drag points. You can also pick a numbered **Point** and type its two values. **Shape Volume**, **Stereo Pan** and **Doppler** place points from 0% to 100% of the time range. **Dynamics** maps signed input to signed output. **Spectrum Filter** and custom **Noise Reduction** use a log scale for frequency.

Keep the points in order from left to right. **Add Point** inserts one between its neighbours. Choose **Remove Point** to remove the current one where allowed. Keep at least two. Time and signed-amplitude curves have fixed ends. Open **Graph range** to change the vertical scale. **Minimum** and **Maximum** use dB for Spectrum Filter and dBFS for Noise Reduction. Use **Reset Invalid Curve** if stored points cannot be read.

The reset arrow beside an interior point’s position puts it halfway between its neighbours. On a frequency graph the distance is measured in octaves. Resetting a frequency at either end returns it as close as possible to the original end frequency. Reset a level to use the factory curve’s value at that position. If a field shows an error, correct or reset it before selecting another point, previewing or applying the effect.

![Spectrum Filter with a middle keyframe selected and controls for the keyframe time, point frequency and gain.](images/spectrum-curve.png)

Expand **Inspect Input Spectrum** in Noise Reduction, Spectrum Filter, Multiband Compressor or Parametric EQ. Pick **Analysis channel** if there is more than one. Set **Analysis position (%)** and enter **Measure frequency (Hz)**. Read the closest FFT bin’s level and frequency. In Current spectrum noise mode, the noise profile position sets the window.

Choose an FFT window of 256, 512, 1,024, 2,048, 4,096, 8,192 or 16,384 samples. A large window tells close frequencies apart and covers more time. Choose an overlap of 50%, 75%, 87.5% or 93.75%. A larger overlap takes more readings over the same time.

In Equalizer or Parametric EQ, open **Inspect EQ Gain**. Enter **Measure at (Hz)** up to half the sample rate to read the expected gain. To check the real audio, open **Compare EQ Bands in Audio**. Choose the **Comparison channel** and **Window position in selection (%)**. The readout shows the time range and the change in energy by band. It flags very quiet bands below the measurement floor. In Fade In and Fade Out, **Inspect Fade Gain** gives the frame and gain in percent at the chosen spot.

## More Effects

Select a passage and open **Effects**. You can also press **Command+Shift+P**, type the name of an effect and press **Return**. Choose **Preview** and switch between **Processed** and **Original** to check the result.

### Fades, polarity and DC offset

- Under **Volume and Fades**, **Fade In** and **Fade Out** move from **Start level (dB)** to **End level (dB)**. Both fields accept −160 to +24 dB. By default, Fade In rises from silence to unity gain and Fade Out does the reverse. Under **Interpolation**, choose **Linear amplitude** for equal changes in amplitude per frame or **Linear decibels** for equal steps in dB. For a six-second fade-out, select the last six seconds and choose **Fade Out**.

  ![Fade In with the start level set to minus 160 dB and the end level at 0 dB.](images/fade-in.png)

- **Channels and Stereo → Invert…** flips the polarity of each target channel. To fix one side of a stereo sound, target that side first. **Time and Pitch → Reverse…** plays the marked samples back to front. Both effects have preview and apply controls and no number fields.
- **Restoration → Remove DC Offset…** takes out each channel’s average value to centre its waveform at zero. Set **Track changes over (s, zero for whole selection)** to 0 for one correction, or up to 60 seconds to follow changes in bias.
### Low-pass and high-pass filters

Open **Effects → Filters and EQ**. **Low-pass Filter** attenuates frequencies above **Cutoff (Hz)**. **High-pass Filter** attenuates frequencies below it. At the cutoff the level is 3 dB down. Set the cutoff between 20 and 20,000 Hz and below half the sample rate. To reduce rumble in speech, start with a high-pass cutoff of 60–100 Hz and listen for any loss of warmth.

Choose a **Filter slope** of 6, 12, 24, 48, 60 or 120 dB per octave. Turn on **Use second-order cascade filters** to set **Filter stages** from 1 to 20. More stages give a steeper slope. **Sweep cutoff over selection** moves the cutoff to **Final cutoff (Hz)** over the selected passage.
### Noise Gate

Choose **Effects → Dynamics → Noise Gate…**. Set **Threshold (dBFS)** between the level of the room noise and the quietest parts of the words you want to keep. The range is −80 to 0 dBFS. **Open time (ms)** controls how quickly the sound returns to full level. **Close time (ms)** controls how quickly it fades when the gate closes. **Maximum reduction (%)** sets how much the gate attenuates the signal. At 100% it can mute the signal completely.

If the gate opens and closes repeatedly, increase **Hysteresis (dB)** (0–24). This lowers the closing threshold relative to the opening threshold. Use **Ignore sounds shorter than (ms)** to prevent brief spikes from opening the gate and **Ignore silence shorter than (ms)** to keep it open through short gaps. Listen for missing consonants at the start and end of words.
### Compressor

Choose **Effects → Dynamics → Compressor…**. The compressor reduces changes in level above **Threshold (dBFS)** (−80 to 0). Set **Compression ratio** from 1 to 100. At 4:1, a 4 dB rise above the threshold produces about a 1 dB rise at the output once the detector settles. **Knee (dB)** softens the transition around the threshold. Set 0 for a hard knee or up to 24 dB for a softer one.

**Detector** follows peaks by default. Choose **RMS** for a response based on average signal energy. **Attack (ms)** (0.1–500) sets how quickly gain falls. **Release (ms)** (1–5,000) sets how quickly it recovers. The loudest channel controls the gain for all channels unless you turn on **Process channels independently**.

**Output gain (dB)** ranges from −24 to +24 and defaults to 0. **Processed mix (%)** starts at 100%. Lower it to blend in the original sound.
### Echo

Choose **Effects → Delay and Modulation → Echo…**. Under **Delay timing**, choose **Milliseconds** to set **Delay (ms)** from 10 to 1,500. For echoes in time with music, choose **Tempo**. Set **Tempo (BPM)** from 20 to 400 (default 120) and **Note length** from a sixteenth to a whole note. The list includes dotted notes and triplets. The default is a quarter note.

Set **Echo level (%)** for the repeats and **Source level (%)** for the direct sound. Both range from 0 to 200. Source level defaults to 100. **Feedback (%)** (−99 to +99) feeds the delayed signal back into the effect. Negative feedback inverts its polarity. **Number of echoes** limits the effect to 1–128 repeats. Normally, zero feedback gives one echo. **Apply echo level to each successive repeat** compounds the level at each tap and uses feedback for decay.

**Alternate stereo channels** moves repeats between left and right. Turn on **Generate tail** to let repeats continue beyond the selection. Leave it off to keep the original duration.
### Reverb

Choose **Effects → Delay and Modulation → Reverb…**. **Amount (%)** controls the level of the reflections. **Source level (%)** controls the direct sound (0–200, default 100). **Reverb time (s)** sets the decay from 0.05 to 20 seconds. **Pre-delay (ms)** sets the interval before the first reflections, from 0 (the default) to 500 ms.

Increase **Delay scale (%)** (10–400) to spread out the reflections and suggest a larger space. **High-frequency damping (Hz)** controls where the reflections begin to lose brightness (500–20,000 Hz, default 6,000). For stereo, **Stereo width (%)** ranges from mono at 0 to wide at 150, with a default of 100.

Turn on **Generate tail** to let the reverb decay beyond the selection. It’s off by default. To check the tail on a long selection, set the preview to start at the end.
### Stereo Pan and Reduce Centre

Open **Effects → Channels and Stereo**.

- **Stereo Pan** applies a **Balance (%)** curve to each selected pair. Use −100 for left, 0 for centre and +100 for right. **Change volume only** lowers the opposite side. Clear it to mix some of the opposite side into the chosen channel. To inspect the source, expand **Show Input Balance**, choose a **Stereo pair** if offered and move **Measure balance at position**.
- **Reduce Centre** cuts what left and right share, such as a vocal in the middle. Set **Amount (%)** for the basic cut. **Mix cancellation with bandstop-filtered stereo** adds the filtered original at **Bandstop gain (dB)** to the stereo difference at **Cancellation gain (dB)**. **Bandstop from (Hz)** and **Bandstop to (Hz)** set which part of the source it cuts. At an upper edge of half the sample rate, the filtered sound keeps only the frequencies below the lower edge. The effect can also change drums, bass and other sounds in the centre. Preview a sound you know.

## Volume, filters and stereo effects

### Clean up a recording with Effects → Restoration

Mark the problem passage with some clean audio on both sides. Select just the affected channels if necessary. Choose one of the five tools below in **Effects → Restoration**, then choose **Preview** and switch between **Original** and **Processed**. **Play Difference** lets you hear what the repair changes. If you hear parts of words or notes you want to keep, reduce the treatment or lower **Restored audio (%)**. This control blends the original at 0% with the full repair at 100%, the default.

![Reconstruct Damaged Audio set to repair dropouts and clipped peaks, with separate thresholds, Advanced and Play Difference.](images/restoration.png)

Leave **Output difference only** off to apply the repair. Turn it on only to keep the difference signal instead. The other preview button then reads **Play Restored Audio**. Click **Apply to Audio** and listen again at both ends. Undo and change the settings if the treatment is too strong.

- **Adaptive Noise Reduction** follows a changing background without a separate noise sample. **Noise tracking time (s)** starts at 1.2. Shorter times follow changes faster but can dull sustained notes. **Noise estimate (%)** starts at 100. Lower it to protect quiet detail. **Maximum reduction (dB)** limits the cut to 12 dB by default.
- **Remove Hum** cuts a fundamental frequency and its harmonics. Start with **50 Hz mains** or **60 Hz mains**. Adjust **Fundamental (Hz)** if the pitch drifts from the nominal frequency. **Harmonics including fundamental** starts at 6. Set it to 1 for a single tone. Widen **Notch width (Hz)** from 3 only as far as necessary. Wider notches also remove more of the surrounding sound.
- **Reduce Reverb** turns down lingering reflections. Match **Room decay (ms)** to the time it takes sound to die away, starting at 600. Increase **Protect early sound (ms)** from 40 if the starts of words sound thin. **Maximum reduction (dB)** starts at 12.
- **Remove Mouth Clicks** finds short, sharp changes against the surrounding speech. **Click to background ratio** starts at 8. Raise it to leave more consonants alone. Lower **Minimum click level (dBFS)** from −42 to catch quieter clicks. **Maximum click length (ms)** starts at 2.
- **Reconstruct Damaged Audio** estimates missing samples from the sound on either side. Under **Repair**, choose **Dropouts and clipped peaks**, **Dropouts** or **Clipped peaks**. The relevant thresholds appear for each choice. **Dropout ceiling (dBFS)** starts at −90 and **Clipping threshold (dBFS)** at −0.1. **Maximum damage length (ms)** starts at 8. Longer gaps, isolated zero crossings and defects without surrounding samples stay as they are. Check the repaired peaks before export.

### Effects → Volume and Fades

- **Auto Gain** follows changes in level. Set **Target peak (dBFS)** from −36 to 0. **Maximum gain (dB)** limits the boost from 0 to 60. **Response time (ms)** sets how fast the gain changes. **Peak update interval (ms, zero for continuous)** sets the measurement period. Use 0 to follow the signal at all times. **Ignore levels below (dBFS)** keeps very quiet sound from driving the gain up. While previewing, expand **Preview gain by channel** to see the measured gain. Try a small cap on the gain in an interview so the room tone stays low.
- **Shape Volume** uses a curve across the marked time. Select a point and enter **Position (%)** and **Gain (dB)** (−160 to +24). Choose **Linear amplitude** or **Linear decibels** under **Interpolation**. To turn down a laugh, set a point at 0 dB on each side. Add points at the start and end of the loud part and lower them. Preview both edges.
- **Match Volume** sets an **RMS target (dBFS)** from −60 to 0 (default −18). Under **RMS measurement**, choose **All samples** to include pauses. This is the default. **Exclude windows below −44 dBFS** omits quiet 50 ms windows. A partial final window contributes only the samples it contains. Click **Measure RMS** after changing the setting. The prediction and applied gain use the same measurement.

  ![Match Volume with the RMS measurement menu, target, peak ceiling and Measure RMS button.](images/match-volume.png)

- **Loudness** sets an **Integrated loudness target (LUFS)** from −60 to 0 (default −23). This measurement uses frequency weighting and gating. For a labelled multichannel programme, AUdit weights the surround channels and excludes the low-frequency effects (LFE) channel. It measures a solo channel on its own. Click **Measure Loudness and Range** to check the results. Applying the effect requires at least 400 ms of audio.

#### Keep peaks under control

In either effect, expand **Channel readings and predicted peaks** to check the result at the chosen gain. Set **Maximum sample peak (dBFS)** from −24 to 0. This ceiling applies to sample peaks. Choose how to handle an overshoot under **Peak handling**.

- **Reduce gain to stay below ceiling** protects headroom. The result may fall short of the target.

- **Allow peaks above ceiling** applies the full gain.

- **Abort if ceiling is exceeded** leaves the audio unchanged if the predicted gain would take a peak above the ceiling.

To match two speakers, measure each passage separately, apply the same loudness target with enough headroom, then listen across the join.

### Effects → Filters and EQ

- **Equalizer** cuts or boosts bands. Choose **Equalizer layout**. Ten bands use 31, 62, 125, 250, 500, 1,000, 2,000, 4,000, 8,000 and 16,000 Hz, each with ±18 dB of gain. Seven bands use 60, 150, 400, 1,000, 2,400, 6,000 and 15,000 Hz, each from −48 to +24 dB. **Master gain (dB)** sets the level of the whole result. For a boomy voice, cut one low band a little. Turn on **Match loudness** and compare **Original** with **Processed** before changing another band.

  ![Equalizer with Ten bands selected and controls for inspecting gain and comparing frequency bands.](images/equalizer.png)

- **Parametric EQ** lets you place 1–40 bands. Set **Number of EQ bands**. Turn on the bands to use and pick each band’s **type**. **Bell** is the default type. It boosts or cuts around the chosen frequency. **Low shelf** and **High shelf** boost or cut one side. Set **shelf slope** from 0.1 for a gentler slope to 1 for the steepest and default slope. **Low cut** and **High cut** cut one side. Their **Q** controls resonance near the cutoff. **Notch** removes a narrow band.

  For Bell and Notch, choose **Q** or **Bandwidth in Hz** under **Band width units**. A higher Q gives a narrower band. More hertz give a wider one. Keep the width below half the sample rate. Bell and shelf bands have **gain (dB)**. Set **Output gain (dB)** for the full result from −60 to +24 (starts at 0). For a ringing tone, put a Notch at its measured frequency. Use the EQ readouts to check the cut.
- **Bandpass** keeps sound in a band and cuts the rest. **Bandstop** cuts the sound in the band. Set **Centre frequency (Hz)** and **Q** to place and size it. To set the edges, turn on **Set lower and upper frequencies**. Enter **Lower frequency (Hz)** then **Upper frequency (Hz)**. These edges are 3 dB down. Keep them below half the sample rate. Set **Filter stages** from 1 to 15 for steeper edges. **Sweep frequency range** adds **Final lower frequency (Hz)** and **Final upper frequency (Hz)**. The band moves from the first pair to the last across the range.
- **Spectrum Filter** uses **Frequency (Hz)** and **Gain (dB)** points, with gain from −100 to +30. **Master gain (dB)** shifts the full curve. **FFT window (samples)** and **Window overlap** set the analysis detail. To change the curve as audio plays, turn on **Change filter shape over time**. Choose a **Filter keyframe** and edit its curve. **Add Keyframe** puts one between its neighbours. Type **Keyframe position (%)** to move a keyframe between its neighbours. Its reset arrow places it halfway between them. **Remove Keyframe** removes it. Start and end stay at 0% and 100%. Use **Reset Invalid Keyframes** if the saved data cannot be used.
- **Effects → Restoration → Pop/Click…** uses nearby samples to fix short spikes. **Impulse threshold (dBFS)** (−100 to −3) sets how far the spike must be from its neighbours. **Tolerance (%)** (100–10,000) compares the spike with nearby changes. A lower value can fix smaller spikes and can change sharp notes. Mark a short test, use A/B, then treat more of the sound if words and sharp notes stay clear.
- **Smoother** averages each sample with its neighbours. Set **Samples on each side** from 1 to 128. Turn on **Set exact filter length** to set **Filter length (samples)** from 1 to 256. A longer span takes out more high-frequency detail. **Output gain (dB)** sets the level after the filter.
- **Effects → Silence → Silence Reduction…** shortens quiet gaps. Set **Silence threshold (dBFS)** from −100 to −10 and **Minimum silence (s)** from 0.001 to 30. AUdit keeps the shorter of **Maximum silence to keep (s)** (0–10) and **Silence to retain (%)** of the original gap. To shorten gaps of a second or more to 0.4 seconds, use 1 s, 0.4 s and 100% respectively. Under **Join reduced silences**, choose **Short crossfade** (up to 100 ms), **Full crossfade** across the retained silence or **Direct join**. Listen to a breath and an intentional pause before applying.
- **Effects → Silence → Trim Silence…** removes quiet audio at the ends of a selection. Set **Silence threshold (dBFS)**. Under **Trim edges**, choose **Both**, **Leading only** or **Trailing only**. Set **Padding to retain at each end (s)** from 0 to 10. A low threshold and a little padding help preserve a soft opening or a reverb tail. Pauses within the selection stay intact.

### Effects → Channels and Stereo

- **Channel Mixer** has four routes from −100 to +100%. **Left input to left output** and **Right input to right output** pass each side at 100% by default. **Right input to left output** and **Left input to right output** mix across. Set 0 to mute a route or a negative value to flip its polarity. To swap the sides, set both straight routes to 0 and both cross routes to 100. To put the same mono mix on both sides, set each route to 50. The result stays stereo.
- **Stereo Center** changes the shared sound with **Centre gain (dB)**. **Left side gain (dB)** and **Right side gain (dB)** change the sounds split off from the centre. Set **From (Hz)** below **To (Hz)**. The FFT window and overlap set frequency detail. Try lowering the centre in the speech band and listen to the change in both voice and music.

- **MaxMatch** matches left and right RMS where both have sound. It then raises or lowers their shared peak to full scale. A silent side stays silent. There are no settings. Use Change Volume or Peak Normalise after it to leave headroom.

## Processing effects

Mark the passage. Open **Effects**, or press **Command+Shift+P** and type the effect’s name. Effects with controls can have presets.

### Level and channel processing

Open **Effects → Dynamics** for compression, expansion and limiting. For **Multichannel Mixer** or **Offset**, use **Effects → Channels and Stereo**. For **Interpolate**, use **Effects → Restoration**.

- **Dynamics** uses a curve to map input samples to output samples. Set **Input amplitude (%)** and **Output amplitude (%)** from −100 to +100 at each point. A straight diagonal passes the sound as it is. Flatten the outside parts to soften peaks. Keep zero input at zero output to avoid a DC offset.
- **Compressor/Expander** offers four choices under **Mode**. **Ratio above threshold** acts above **Threshold (dBFS)**. Set **Ratio (below 1 expands)** from 0.25 to 20. The **Knee (dB)** and **Detector** controls work as in [Compressor](#compressor). **Multiply loud audio** and **Multiply quiet audio** apply **Threshold multiplier (dB)** above or below the threshold respectively. In these two modes, **Anticipate attack** looks ahead and **Smooth gain changes** softens transitions.

  In the first three modes, **Attack (ms)** and **Release (ms)** control timing. Use **Output gain (dB)** to adjust the processed level and **Processed mix (%)** to blend in the original.

  The fourth mode, **Sample peak limiter**, caps samples at **Threshold (dBFS)**. **Release (ms)** sets the recovery time. Set 0 to update the gain at every frame. The **Hard limit at -6dB** preset caps peaks at −6 dBFS. In all four modes, **Process channels independently** gives each channel separate gain. Leave the channels linked to preserve their balance.
- **Multiband Compressor** splits the sound. Set **Number of bands** to **Three** or **Four**. A crossover divides two bands. Enter **Lower crossover (Hz)**, **Middle crossover (Hz)** and, for four bands, **Upper crossover (Hz)** in ascending order. **Synchronize band settings** copies changes to the same controls in other bands. **Process channels independently** separates their detectors. Set **Shared attack (ms)** and **Shared release (ms)** to time all bands. Turn on **Individual band timing** to set each one. **Processed mix (%)** starts at 100%. Lower it to keep more of the input dynamics at the same crossover phase.

  Each **band processing** switch can bypass its band. Under **Mode**, compress loud sounds, expand quiet sounds, limit peaks or gate quiet sounds. Set **Threshold (dBFS)** for the point at which it acts. **Ratio** sets how much it compresses or expands. **Knee (dB)** softens the change and **Gain (dB)** sets that band’s output. **Attack** and **Release** set detector timing. To even out bass and keep consonants clear, process the low band, bypass the rest and compare with the source.
- **Multichannel Mixer** sets a percentage for each **Input n to output m** route. At first, each input goes to its own output. Each output sums its routes. Set a route to zero to mute it or use a negative value to flip its polarity. To send input 1 to outputs 1 and 2, set both its routes to the same level. Clear routes you do not need. Check the peaks when you sum several signals.
- **Offset** adds a fixed value to each sample. Set **Shift (% of full scale)** from −100% to +100% for all channels. Turn on **Set each channel independently** for separate shifts. **Scan Offset** measures each channel’s mean and fills in an equal shift in the other direction. Check the fields. Then preview and apply.
- **Interpolate** replaces the samples between the first and last frames with a straight line in each selected channel. To repair one bad sample, select it with one good frame on either side. Preview before you apply the repair. All detail between those good frames will be lost.

### Time, pitch and rate

Open **Effects → Time and Pitch** for **Playback Rate**, **Resample**, **Pitch** and **Time**. For **Doppler**, use **Effects → Delay and Modulation**.

- **Playback Rate** changes the rate used to play the same samples. Set **Interpret samples at (Hz)** from 8,000 to 384,000. A higher rate plays them faster and at a higher pitch. Use it to fix a file with the wrong rate.
- **Resample** calculates new samples at the **Output sample rate (Hz)** you choose (8,000–384,000 Hz) while preserving timing and pitch. Like **Playback Rate**, it changes the entire waveform. To change the rate only for export, use **Encoder Settings…**.
- **Pitch** offers **Semitones and cents** or **Percentage** under **Set pitch by**. Set **Pitch shift (semitones)** from −24 to +24 and **Fine tune (cents)** from −100 to +100. There are 100 cents in a semitone. For a ratio, set **Pitch scale (%)** from 25 to 400. At 200 the pitch doubles. Turn on **Preserve tempo** to hold the length. With it on, **Use adjustable FFT synthesis** shows the FFT window and overlap. With Preserve tempo off, the length also changes.

  ![Pitch effect with Preserve tempo checked and a semitone shift and fine tuning available.](images/pitch.png)

- **Time** changes tempo or length. Use **Set tempo by → Percentage** for **Tempo (% of original)** from 25 to 400. At 200 it plays twice as fast. Choose **Target duration** to set **Target duration (s)**. Choose **Tempo in BPM** to enter **Original tempo (BPM)** and **New tempo (BPM)**.

  Turn off **Preserve pitch** to change pitch and speed together. With it on, **Time-stretch algorithm → Apple time-pitch** uses the system effect. **Similarity** matches overlapping pieces of waveform. **Similarity window (ms)** sets the piece’s length. **Similarity search (ms)** sets how far to look for a match, and **Similarity overlap (%)** sets how much the pieces share. **Frequency-domain** uses the FFT window and overlap. **Oscillator synthesis** changes how the effect rebuilds phase. **Separate transients, noise and tonal components** handles those parts on their own. For a big change, listen to speech and sharp beats before you apply it.
- **Doppler** changes pitch and speed together over time. Set each **Position (%)** in the source and **Speed (%)** from 25 to 200. A speed above 100 raises pitch and takes less time to play those samples. To hear an approach and retreat, start fast and finish slow. The new length can differ from the source.

### Voice, modulation and spectral effects

Open **Effects → Voice and Censoring** for **Voice Over** and **Censor Tone**. For **Mechanize** or **Flanger**, use **Effects → Delay and Modulation**. For **Frequency Blend**, use **Effects → Filters and EQ**.

- **Voice Over** mixes the clipboard with the marked background. Copy the speech and mark the background where the voice should start. Open the effect. **Background level under voice (dB)** sets how far the music drops. **Foreground gain (dB)** sets the voice level. **Foreground silence threshold (dBFS)** helps tell a word from room tone. **Fade background down (s)** and **Fade background up (s)** set the ramps. **Silence allowed (s)** keeps the music down during short gaps. If the voice runs longer, the result grows to fit. Use separate tracks if you plan to change the mix later.
- **Censor Tone** masks or replaces a passage. Under **Censor source**, choose **Tone**, **Buzz**, **Siren**, **Static**, **Gibberish** (scrambled source), **Clipboard**, **Ding** or **Ding dong**. Tone, Buzz and Siren use **Tone frequency (Hz)** from 40 to 8,000 and below half the sample rate. Clipboard repeats the copied sound as needed. **Censor level (dB)** and **Original level (dB)** set the blend. **Transition (ms)** blends at the edges. To hide a word, mark the full word and set the original level to −160 dB. Preview both edges, since the blend can keep some of the word.
- **Mechanize** changes the sample gain with a wave. Under **Modulating waveform → Sine**, **Triangle**, **Square** or **Clipboard**, pick the source. Set **Modulation frequency (Hz)** for a built-in wave. Clipboard repeats the sound you copied. Use **Modulation mix (%)** from 0 to 100 to blend it with the source.
- **Flanger** adds a short delay that moves. **Fixed delay (ms)** sets the base and **Sweep depth (ms)** sets how far the delay moves. **Sweep rate (Hz)** sets the pace. Under **Delay modulator**, choose sine or triangle. **Feedback (%)** sends delayed sound back through the effect. A negative value flips its polarity. **Flanger level (%)** sets the delayed level. Turn on **Set source level independently** to set **Source level (%)**. **Opposite stereo modulation** offsets the sweep on the other side. **Tremolo depth (%)** moves the level up and down. It shows **Tremolo frequency (Hz)** and **Tremolo waveform** (sine or triangle).
- **Frequency Blend** mixes a change in the spectrum with the source. Set the input band with **From (Hz)** and **To (Hz)**. **Pitch shift (%)** can move the result outside that band. **Frequency sustain (%)** sets how much earlier sound stays at its measured pitch. **Feedback (dB)** sends some of the shifted sound through the shift again, even when it falls outside the input band. **Wet gain (dB)** sets the level of the changed signal. **Dry gain (dB)** sets the level of the whole source. **FFT window (samples)** and **Window overlap** set detail and update rate. They start at 1,024 samples and 50%. Try a small pitch shift and low wet gain, then listen to how the notes end as you raise sustain.

## Chain built-in effects and plug-ins

### Create a command macro

A macro runs a sequence of editing commands on a selection or a set of ranges. Choose **Edit → Macros → Command Macros…** with a sound or project open. Click **New** or choose **New macro** in **Saved macros**. To edit an existing macro, choose its name instead. Enter a unique **Macro name** and type one command per line in **Macro commands**. Blank lines and lines beginning with `#` are ignored.

Choose **Save Macro** before switching macros or closing the window. Otherwise you’ll lose unsaved changes. Renaming a saved macro preserves its shortcut. **Delete Macro** removes the selected macro and moves focus to the next name, or the preceding name at the end of the list. Deleting the last macro leaves a new draft.

![The Command Macros editor with a two-line sequence that sends named breaths to edit review.](images/command-macros.png)

Use **Rehearse…** before saving a new macro. Select editable audio first. In a project, select unlocked tracks and all channels. Check the source and **Processing order**, then click **Rehearse**. Read the **Log** for the last command reached, the resulting frame count and selection or the number of edits that would be staged. **Stop** cancels the run. Click **Done** to return to the draft. A rehearsal leaves the audio, brackets, pending edits and Undo history alone.

![A rehearsal of three commands on the first channel, showing the resulting selection and duration.](images/macro-rehearsal.png)

Return to the editor and choose the saved macro under **Edit → Macros**. To assign a shortcut, search for the macro by name in **AUdit → Keyboard Shortcuts…**. A waveform macro uses the current edit channels. In a project, select unlocked tracks and choose **Both Channels**. A macro starts with the current selection. If any step fails, the audio stays unchanged. **Undo** reverses the entire edit.

- `Selection` restores the original brackets. `All` selects the entire sound or project. `Range 100 800` selects frames 100 to 799 inclusive.
- `Named` selects all named ranges. `Named Breath` selects names beginning with “Breath”. `Exclude Breath 2` removes the exact match. Range names ignore case. Exclude ranges before using `Expand 10` to add up to ten frames at each end. Each range must contain audio and the ranges must be separate when processing begins.
- `Gain -5` lowers each passage by 5 dB. `Normalize -1` sets each passage’s sample peak to −1 dBFS. Use a decimal point and values from −96 to +24. Other commands are `Fade In`, `Fade Out`, `Mute`, `Invert` and `Reverse`.
- `Chain Voice` runs the saved built-in chain named “Voice”. Match the spelling and capitalisation exactly. The chain must work without clipboard input and preserve the duration, channel count and sample rate. `Cut` closes the gaps without replacing the clipboard. It must be the last step and must leave some audio in the document.
- End with `Stage Gain -5` or `Stage Cut` to propose edits for review. Only selection commands can precede a staged edit. Press **Shift+B** to review the proposals. Finish any pending review before running a macro that changes the audio directly.

For example, suppose you have twelve ranges called “Breath 1” through “Breath 12”. This macro proposes lowering ten of them by 5 dB. To process them immediately, replace the last line with `Gain -5`.

```text
Named Breath
Exclude Breath 2
Exclude Breath 10
Stage Gain -5
```

### Keep effects editable

The usual **Effects** commands change the samples when you apply them. To keep an effect adjustable, select a passage in a waveform or move the playhead over an unlocked project clip and choose **Effects → Effects Rack…**.

![Effects Rack with Invert and Change Volume on both channels, showing the gain field and bypass controls.](images/effects-rack.png)

1. Choose a range in **Apply new steps to** and set **Channels** for the next effect. Select part of the sound before opening the rack to choose between **Selection** and **Entire Clip**. Without a selection the step covers the sound or clip.
2. Choose **Add Effect** or **Add Plug-ins…**. The menu explains why a preset cannot run here. Rack steps must preserve the length, sample rate and channel count and work without the clipboard. For example, a delay can run within the selection but cannot extend it. AUdit checks the plug-in’s channels before adding it.
3. Select a step or move through the list with Up and Down Arrow. You can also assign keys to **Previous Step** and **Next Step**. For a built-in effect, choose **Step Presets** to load a preset. Enter a name and choose **Save Step Preset** to use these values in other edits. **Remove Step Preset** deletes a saved preset. **Reset Step** restores the effect’s factory values. These changes leave the ranges and channels alone. **Edit Plug-in…** opens the insert settings. **Step channels** changes the channels. **Use Selection** or **Use Entire Clip** replaces all the step’s ranges.
4. Each line gives the start and finish in seconds from the start of the clip, then the first and last affected source frames. Negative times refer to audio before a trimmed clip. Cutting or replacing samples can split a step into several ranges. Pasted audio stays outside them.
5. **Move Up** and **Move Down** change the processing order. **Remove** selects the next step, or the previous one if you removed the last step. **Bypass step** skips one effect. **Bypass rack** plays the original and keeps the settings.
6. Choose **Preview** and compare **Original** with **Processed**. The processed version needs an active step in the preview range. **Match loudness** adjusts the listening level only. **Measure A/B** compares levels before that adjustment. Use **Listening Options** to choose the measurement, switching position and, where available, the other channels or project mix. **Stop** also cancels a render in progress.

![A rack comparison reports the source frames and an RMS listening adjustment of 5.6 dB.](images/rack-comparison.png)

- **Save Rack** keeps the effects editable. To store the processed audio in a disk-backed buffer, tick **Freeze** and choose **Freeze Rack**. Clear the box to edit again and choose **Unfreeze Rack**. To go back to the original, remove all the steps and choose **Restore Original**.
- **Render to Audio** replaces the rack with the processed samples in one undoable edit. **Cancel** discards the changes you made in this window.

#### Share a sound with a rack

**Local rack** beside the document name means the audio file plays the saved result. AUdit stores the original and settings separately on this Mac. Reopen the same file in the same location to edit them. **Save As** keeps an editable rack for the new file on this Mac. Moving or replacing a file can break the link. **Manage Saved Sessions…** lists and protects rack originals.

To share the sound alone, open **File Information…**, choose **New Rendered Copy** and save the new document. The original window stays editable. To share an editable clip, save its project. The project carries the original and the rack. The recipient can play the result without the plug-ins but needs them to change the processing.

![File Information identifies a local rack and offers New Rendered Copy.](images/rack-file-information.png)

If the title says **Rack original unavailable**, open **File Information…** and choose **Locate Original…**. Select the dry recording with the same frame count, channels and sample rate. AUdit rebuilds the rack in a new document. Compare it with the saved mix before saving. If the rack settings themselves are damaged, restore the Waveform Racks folder from a backup and reopen the sound.

![Locate Original and New Rendered Copy in File Information when the rack source is missing.](images/rack-recovery.png)

### Render a built-in effect chain

1. Mark the sound. In a project, select the tracks too. Choose **Effects → Effect Chain Editor…**. Check **Apply to**. If a step needs a noise profile or a voice over the mix, copy the reference or voice first.

   ![Effect Chain with Half volume loaded, the Change Volume step selected and its gain and preset controls visible.](images/effect-chain.png)

2. Click **Add Effect** and pick an effect. Repeat to add more. They run from top to bottom. For example, put a high-pass filter before a compressor to stop low rumble from driving it. The list shows effects that fit the channels and keep the rate.
3. Select a step to set its values, modes and curves. Use **Step Presets** to load an effect preset into that step alone. **Save Step Preset** and **Remove Step Preset** work as in the rack. Expand **Advanced** where available. Use a reset arrow for one control or **Reset Step** for the whole effect. Use **Bypass** to skip it and keep its settings. **Move Up** and **Move Down** change the order. **Remove** deletes the step. Keep at least one valid step on for a processed preview or Apply.
4. Choose **Preview** and switch between **Original** and **Processed**. You can match loudness and include the other channels or project mix. To save the order, settings and bypasses, enter a **Chain name** and choose **Save Chain**. Confirm **Replace Chain** to use an existing name. **Remove Chain** deletes a saved chain and keeps the steps in the editor. To reopen a chain, choose it in **Presets** or press **Command+Shift+P**, type the chain’s name and press Return.
5. Choose **Apply Chain to Audio** to render the active steps in one undoable edit. Choose **Cancel** to close the sheet.

Opening a saved chain in a project copies its steps and bypass settings into the project. Running a macro that uses a saved chain keeps a copy too. Other chains remain available from this Mac. Saving a chain under the same name in the project leaves the original on this Mac unchanged. Removing the project copy makes the Mac’s version available again.

If AUdit can’t read a chain, the window lists its name. Open the project in a version that supports all its effects, or rebuild the chain and save it under that name. Check the steps and preview the new chain before applying it.

![Effect Chain lists an unavailable chain called Programme above the step list.](images/chain-missing.png)

### Choose the scope of a plug-in chain

- **Repair a passage.** Mark it and choose **Effects → Apply Plug-ins to Selection…**. In a waveform, **Effects → Plug-in Chain…** opens the same sheet. Check **Apply to**. In a project, the edit acts on the chosen tracks and channels before the mix and track effects. Choose **Preview**, switch between **Original** and **Processed** and use **Match loudness** or the context switch to check the sound. Choose **Apply to Audio** to commit. Undo restores the samples.
- **Keep an effect adjustable.** Select one unlocked project track and choose **Effects → Track Effects…**. Check the title for the track name. In a project, **Plug-in Chain…** also opens the selected track’s chain. In a sound, **Track Effects…** puts the sound on a track. You can set up inserts this way before recording. **Cancel** returns to the waveform if you haven’t made any other changes. For the whole mix, use **Effects → Master Plug-in Chain…**. Save the project to keep the inserts. Mix export uses the track and master effects.
- **Change an effect while listening to live input.** During an input check or take, open the live editor in the project’s **Recording** menu. It lists the track and master effects you can change. You hear the changes through the monitor. The project keeps them when monitoring stops.

![Selection Plug-in Chain with the Apple High-pass Filter ready to preview on both channels.](images/selection-insert.png)

### Build and edit an insert chain

1. Click **Add Effect…** and use **Search audio effects** to find a name or maker. **Built-in Effects** lists Apple High-pass Filter, Low-pass Filter, Parametric EQ, Dynamics Processor, Delay and Reverb. **Installed Plug-ins** lists other Audio Units and VST3 effects AUdit found. Click a name to add it, or **Close** to leave the picker.
2. To scan another VST3 folder, click **Add VST3 Folder…** and choose the folder that holds the effects. Use **Folders → Remove** to stop scanning it. Settings also has a folder list and a rescan control. The list of effects and their controls depend on what is installed on your Mac.
3. Select the insert. **Open Plug-in Editor** uses your editor choice. **Parameters…** shows the controls the plug-in publishes. Drag a slider or type a value. With VoiceOver, adjust the number field for an Audio Unit or use the VST3 field’s **Increase** and **Decrease** actions. The last accepted value stays in use while an entry is invalid. The reset arrow restores the value from when you opened this window. Read-only parameters stay unavailable. A vendor editor has the controls the plug-in provides. In a vendor editor, click **Read Plug-in Display** in the title bar to read the text AUdit recognises on screen. You can select and copy it. To check an exact number, use the published parameter.
4. Turn on the box by an insert to use it. Clear the box to skip it and keep its settings. Move or remove a row with **Move Up**, **Move Down** and **Remove**. Each stereo insert can use **Process channels → Both Channels**, **Left Only** or **Right Only**. Choose **Save Inserts** for a track, master or rack, or **Apply to Audio** for a selection.
5. To assign a VST3 shortcut, open **Parameters…** or **Live Parameters…**. In **AUdit → Keyboard Shortcuts…**, find the plug-in or parameter. Assign **Increase**, **Decrease** or **Focus** to a writable parameter. For direct entry, assign **Focus** to its **Value** field. The separate **Reset** command restores the opening value. Each increase or decrease moves a continuous value by 1% of its range or a stepped value by one step. **Close Editor** uses the document’s Close shortcut until you assign a separate key. If a vendor control has no accessible action, look for the corresponding value in **Parameters…**.

The plug-in window shows the name of the sound or project, including during an input check. To get back to the editor, press **Option+F8** or choose **Window → Return to Document**. The VST3 window has its own **Window** menu with **Bring Related Windows Forward** and **Arrange Related Windows on This Screen**. Those commands use the same keys as in AUdit unless you assign different keys for the plug-in.

![Apple High-pass Filter showing the name of its sound, audit-demo.wav, above the cutoff frequency and resonance controls.](images/audio-unit-window.png)

If a plug-in is missing, expand **Unavailable plug-ins** above the tracks. It names the track or master insert. Playback skips it and keeps its settings. Restore it, then choose the project’s **Mix → Recheck Project Plug-ins**. To export without the plug-in, bypass the insert. Export needs the active effects on audible tracks and the master. Input monitoring needs its active effects too.

Play the full project or export the whole mix to hear track and master tails. A waveform plug-in repair ends at the marked edge. **Hear the full tail** can extend its preview beyond that edge. AUdit uses a reported tail when it has one. It can measure an Audio Unit past that length. When no length is reported, AUdit measures until it finds one second below −120 dBFS, then trims that silence. AUdit caps extra, unknown or infinite tails at 30 seconds per insert.

## Process a folder of recordings

**Tools → Batch Processing…** reads files from disk. Save any edits you want to include before opening the tool.

1. Choose **Add Files…** or **Add Folder…**. To scan folders within a folder, turn on **Include subfolders** before you choose it. AUdit sorts the paths and adds each one once. It skips hidden items, symbolic links and packages. To take a file out of the list, select it and choose **Remove**.

   ![Batch Processing with two demo sounds in Input files and Add Step below the list.](images/batch-processing.png)

2. Choose **Output encoding**. Open **Encoder Settings…** to set the rate, channel layout and codec options for this batch. Leave **Processing steps** blank to change just the format. For example, add a folder of lossless files and choose MP3 to make listening copies.
3. For a built-in effect, choose **Add Step → Effect…**. Pick the effect in **Operation**. **Step Presets** can load a saved setting or reset the step. Change the values you need, including those under **Advanced**. Correct or reset any unfinished field. Choose **Apply** to add it or **Cancel** to close the step editor. For an effect that uses clipboard audio, copy the reference before you open Batch Processing. This applies to clipboard noise reduction, modulation, censorship and voice effects.

   ![Change Volume in a batch step with Step Presets, a gain field and a reset button.](images/batch-step.png)

4. To cut, keep or mute a stretch of audio, choose **Add Step → Edit…**. **Keep Time Range**, **Delete Time Range** and **Silence Time Range** use **Start (seconds)** and **Duration (seconds)**. Keep saves just that part. Delete closes the gap. Silence keeps the same timing. **Prepend Silence** and **Append Silence** use just the duration. You can enter 0 to 604,800 seconds. AUdit rounds to frames and stops at the end of the file.
5. To test a file or limit a step, choose **Add Step → Condition…**. **Skip File If Shorter Than** and **Skip File If Longer Than** use **Duration (seconds)**. **Apply Next Step Only to Mono**, **Apply Next Step Only to Stereo** and **Apply Next Step Above Sample Rate** control the next effect or edit. Set **Sample rate (Hz)** for the rate check. Put an effect or edit right after the condition. Each check uses the sound as it is at that point in the list. Put a length check before a trim to test the original length.
6. Select a step and choose **Edit…**, **Remove**, **Move Up** or **Move Down**. For example, put the stereo check first, then Channel Mixer, then Peak Normalise. That runs Channel Mixer on stereo files and normalises all the files.
7. To keep the steps for another batch, choose **Save Recipe…**. The JSON file keeps the step order, values, output format and encoder options. **Load Recipe…** fills in those choices and leaves the input list as it is. If an older recipe names only the format, the window uses your current encoder defaults.
8. Choose **Process to Folder…** and pick the output folder. In **Review Batch**, read **Processing order** and the counts at the top. Select a file to check its source, sample rate, channels and destination. The log explains skipped files and names numbered to avoid collisions.
9. To test an input, select a ready file and click **Rehearse Selected**. AUdit processes the recording, encodes a temporary copy, opens it to check the result and removes the copy. Read the resulting frame count, rate and channels in **Log**.
10. Click **Write Ready Files**. Use **Stop** to interrupt the batch. Completed outputs stay in place. After a failure or interruption, fix the reported problem and click **Check Remaining** to check failed or unstarted files again. Review any new names before clicking **Write Ready Files**. AUdit leaves written files, skipped inputs and original recordings alone.
11. Click **Done** to return to Batch Processing. Activate a completed filename to show it in Finder.

![Review Batch with two ready inputs, one skipped file, a numbered destination and a sample rate conversion.](images/batch-review.png)

### Run a saved recipe from Terminal

Run the executable inside AUdit.app. Replace each path with the path on your Mac. Give at least one input file or folder. Create the output folder before you run the command.

```sh
"/path/to/AUdit.app/Contents/MacOS/AUdit" --batch --recipe "/path/to/Recipe.json" --output "/path/to/Outputs" --recursive "/path/to/Recordings"
```

Use `--recursive` to include subfolders. If an effect needs clipboard audio, pass `--clipboard` followed by the reference file. Put `--` before a filename that starts with a dash to end option processing. Use `--batch --help` for the command syntax.

The command prints each output path. Exit status `0` means the batch completed, including any intentional skips. Status `1` means one or more inputs failed. If an input file or folder is missing, AUdit prints its path and continues with the other inputs. Status `2` indicates an argument or job error. If an older recipe omits encoder options, the command uses the original encoder defaults.

## Split a batch of recordings

Choose **Tools → Batch Split Audio…** to split each recording into its own set of files. You can use it with no document open. It reads saved audio and markers, so save any changes you want to include before you start.

### Set up the batch

1. Choose **Add Folder…** and pick a folder, or choose **Add Files…** and pick the recordings. To include folders within a folder, turn on **Include subfolders** before you choose it. AUdit skips hidden items, symbolic links and packages. To drop a file, select its row in **Input files** and choose **Remove**.

   ![Split Batch with two demo sounds, four pieces per file, and Snap cuts to silence turned on.](images/batch-split.png)

2. Choose a method under **Split by**.

   - **Number of pieces** aims for equal lengths within each file. Set **Pieces per file** to a whole number of 2 or more. It starts at 30. With silence snapping off, the lengths differ by at most one sample frame.
   - **Fixed duration** uses **Seconds per piece**. It starts at 60. AUdit rounds the time to the nearest frame. With silence snapping off, any audio left over forms a shorter last piece. A file needs enough audio for at least two pieces.
   - **Existing markers** uses the saved markers inside the file. The frame at each cut starts the next piece. If a file has no marker inside it, AUdit leaves it in place and lists it in the report.

3. For **Number of pieces** or **Fixed duration**, turn on **Snap cuts to silence** to keep cuts away from words or notes. **Maximum shift (seconds)** limits movement in either direction to two seconds by default. AUdit looks for at least 50 ms at or below −40 dBFS on every channel, with quiet audio on both sides of the cut. If there’s no suitable gap, the cut stays at its original position. The number and order of pieces stay the same.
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

**Move originals to the Trash** is off by default. To use it, turn it on in setup or **Batch Preview**, choose an output folder and confirm **Split and Move Originals**. **Cancel** returns you to the tool.

AUdit moves an original to the Trash only after saving and checking all its pieces. Files that failed, files open in AUdit and files marked ineligible stay where they are. The checkbox resets after each batch.

**Cancel** stops the work left to do. AUdit keeps complete sets of pieces it has saved. If you cancel during the move to Trash, files already moved stay in the Trash.

Check the piece counts and errors in **Results**. Select a recording with saved pieces and choose **Show Parts in Finder**. Choose **Back to Setup** to return to the input list. AUdit takes any files it moved to the Trash out of that list.

To run a batch again after an error, choose **Retry Failed Files**. This uses the same split and name settings for files with split or export errors. A recording with all its pieces saved counts as complete, even if the move to Trash failed. To include files the batch did not reach, choose **Back to Setup** from **Results**.

If a failed file had a cut you moved, AUdit opens a new preview for the retry. It keeps your moves when the file still matches the first preview. A changed or missing file shows **Manual cut adjustments cleared**. Check its cuts again. Choose **Split to Folder…** to pick a folder. Set **Move originals to the Trash** again if you want to move the originals.

The pieces retain the original sample rate and channels. AUdit preserves the format of PCM WAV, PCM AIFF, FLAC and Apple Lossless files. It writes other readable formats as WAV. Each piece keeps the tags, artwork and markers its format supports. Marker times are relative to the beginning of the piece. A partial FLAC disc cue sheet may lose the original disc layout.

### Reuse split settings

Choose **Presets…** to keep the split method, piece count or length, silence snapping and names. Enter a unique **Preset name** and choose **Save Preset**. To use it, choose it in **Saved presets** and select **Load Preset**.

- To rename a preset, select it and choose **Rename Preset…**. Enter a unique **New preset name** and choose **Rename Preset**. **Cancel** closes the form.
- To change the settings in a preset, make the changes in setup. Open **Presets…**, select the preset and choose **Update Preset…**. The command is available when the current settings are valid and differ from the preset. Choose **Update Preset** to save the new settings and output names under the same name. Choose **Keep Preset** to cancel.
- To delete a preset, select it and choose **Delete Preset…**, then **Delete Preset**. Choose **Keep Preset** to cancel.

Choose **Close** to return to the batch. The current batch supplies the inputs, folder and Trash choice.

With VoiceOver, move by control name and use VO–Space to activate a control. Interact with **Input files**, **Preview files**, **Proposed cuts**, **Results** and **Saved presets** to read their rows. AUdit reads the new cut position and gives a summary at the end of a preview or split.

To set a key, search for **Batch Split** in **AUdit → Keyboard Shortcuts…**. The list has **Batch Split Audio…** and the controls for preview, names, presets, retries and confirmation. The menu command starts with no key.

## Assemble an album or restore a transfer

Open the recording or project and choose **Tools → Album and Transfer…** before making repairs. AUdit takes a copy of the waveform or renders the current project mix. This first copy remains available for the archive while you edit the source. Save the album before closing the window. Closing discards the album draft.

### Check a transfer

1. For a recording with a calibration tone, mark 1 to 120 seconds of the steady tone with the brackets in the editor. In the album window, use Tab to reach **Section**, then choose **Transfer** with the arrow keys.
2. Enter the nominal **Test tone (Hz)** and **Channel**. They start at 3,150 Hz and channel 1. Use 200 to 50,000 Hz, up to 45 percent of the recording rate. Choose **Measure Selection**. Review measured frequency, speed error, wow, flutter, weighted variation and clipped samples. Check that the tone is clean and continuous.
3. Turn on **Correct steady speed in the master** to change speed and pitch together. For example, a tone one percent high makes the master about one percent longer. This option starts off and resets after a new measurement. It leaves short-term variations alone.
4. Choose **Analysis → Findings → Repair Centre…** to review defects in the recording. After editing, return to the album and click **Refresh Edited Audio**. If the length is unchanged, check the track boundaries. A change in length rebuilds the track list. If you change the sample rate or channel count, start a new album. The original copy remains available for the archive.
5. **Detect Tracks…** replaces the list after confirmation. AUdit splits midway through quiet passages between sounds, retaining every source frame. **Quiet (dBFS)** starts at −45 and accepts −100 to −6. **Minimum (s)** starts at 2 and accepts 0.1 to 60. Check quiet pieces and long pauses by ear.

![Transfer controls for measuring a marked test tone and finding tracks separated by at least two quiet seconds.](images/album-transfer.png)

### Set titles, levels and gaps

The **Tracks** section lists named ranges in chronological order. If there are no ranges, AUdit uses marker boundaries or the entire sound. Select a track in **Album order** with the pointer or arrow keys. VoiceOver reads the title, start in the assembled programme, length, transition, output name and any issues. The total above the list includes added silence. Source ranges under **Checks** exclude the finish frame.

- Change **Title**, **Gap after (frames)** or **Gain (dB)**. Added silence and gain start at zero. Enter a gap up to ten minutes or gain from −96 to +24 dB. Extra silence follows speed correction.
- Use **Move Up**, **Move Down** or **Remove**. Keep at least one track. To omit a test tone, mark just the programme in the source and choose **Use Selection** to replace the selected bounds. **Add Selection** appends a new track.
- **Import CUE or Labels…** replaces the list using positions in the open audio. Use a single-file audio CUE with INDEX 01 starts and optional INDEX 00 gaps, or a UTF-8 tab-separated label file with start seconds, end seconds and title. Put entries in chronological order without overlaps. A point label runs to the next boundary. Explicit spaces between regions become added silence. Check imported gaps for ambience you want to keep.
- **Play Track** auditions the selected track. **Play Transitions** plays every join in sequence with the actual gap. **Context (s)** gives the time on each side, initially 2 seconds and adjustable from 0.1 to 30. Choose **Stop** to end playback.

![Two marked pieces in album order with the first title selected, zero gain and no added gap.](images/album-tracks.png)

### Check track details

Select a row and open **Checks**. **Play Next Join** plays across the gap into the following track. The last track has no following join.

- Leave **Output name** empty to number the separate WAV files in playback order. To override it, enter a name without the extension. Correct any repeated or invalid names before saving.
- If the recording has an **ISRC**, enter its 12 characters. AUdit checks the form and flags duplicates. It writes the code to the CUE sheet and report. Leave the field empty if there is no code.
- Check notes about short CD tracks, rounded CUE positions and chapter times. Use the label file for exact positions. If chapters are too close for the destination, increase the gap or choose another format.

![Checks shows the separate WAV filename, source frames and notes about CD timing.](images/album-checks.png)

### Compare a reference

Select a track and choose **Reference**. In **Align track start with reference frame**, enter the frame in the reference recording that corresponds to the start of your track. Count frames at the album sample rate. The default is frame zero. Choose **Load Reference…**.

AUdit converts the reference for playback, uses the duration common to both recordings and matches their loudness while leaving headroom. It uses RMS for short passages. Switch between **Hear Master** and **Hear Reference** as you listen. Reload the reference after changing the track, offset, correction or sequence. The comparison levels have no effect on the saved master.

![Reference alignment and the two listening buttons before a reference is loaded.](images/album-reference.png)

### Save and verify delivery

Enter an **Album name** (default “Album”) and choose **Delivery**. Enter **Artist** to include the performer in the tags and CUE sheet. Separate tracks carry the title, album name and track number. **Include numbered WAV tracks without added gaps** is on by default. For **Listening copy**, choose AAC (the default), MP3, Apple Lossless or None. Choose None if the encoder cannot represent the channel layout or chapters.

**Include original transfer as 64-bit float WAV** is off by default. If you turn it on, **Original Transfer.wav** contains all the decoded audio from the moment you opened the album window, including anything you removed later. Check it for private material before sharing. Keep the source file separately if you need an exact copy of the original file.

Choose **Save Album…** and pick a parent folder. Use a new name. **Cancel** stops work before publication. Open the resulting folder from the link and check these files.

- **Master.wav** holds the continuous 64-bit float master with track markers. **Regions.txt** gives precise bounds. **Master.cue** uses 75 positions per second and is omitted if there are more than 99 tracks, a start at 100 minutes or later, or two starts at the same CUE position.
- **Delivery.txt** records order, processed frame positions, gain, gaps, speed settings and measurements for the audio files. Check any findings against the delivery settings for each format. Listen to the joins in the master and the listening copy before sharing.

![Delivery options for numbered masters, an optional original transfer and a separate AAC listening copy.](images/album-delivery.png)

## Join files, split chapters and read CDs

To join two or more files, choose **Tools → File Merger…**.

1. Choose **Add Files…**. Select rows and use **Move Up**, **Move Down** or **Remove** to set the order. The first file sets the working sample rate and channel count.
2. Turn on **Add a marker at the start of each file** to name each join. AUdit uses the existing marker title at the start, or the filename when there is none.

   ![File Merger with two demo files in order and Add a marker at the start of each file checked.](images/file-merger.png)

3. Choose **Review Joins…**. The list gives each start and length in frames. Select a file to edit its **Title** or **Gap after (frames)**. Use **Move Up** or **Move Down** to change the order. If you change the first file, AUdit converts the original recordings to match it.
4. Choose **Play Next Join** to hear the end of this file, the gap and the beginning of the next file. **Context (s)** starts at 2 seconds on each side. Enter 0.1 to 30 seconds. **Stop** ends playback.
5. Set **Output name** and **Output encoding**. For join markers, choose WAV, AIFF or FLAC. For chapters, choose MP3, AAC or Apple Lossless. Turn on **Include markers** in **Encoder Settings…**. Choose **Save Merged File…** and give the result a name separate from every input.

![File Merger shows the two input files in playback order, the gap control and Play Next Join.](images/sequence-merge.png)

### Trim an MP3 or M4A and join passages

1. In **Tools → File Merger…**, add one or more mono or stereo MP3 or AAC-LC M4A files with the same sample rate and channel count. Arrange them in playback order and choose **Trim and Join…**.
2. Select a file in **Passages in output order**. Enter **Start frame** and **End (exclusive)** in decoded sample frames. Frame zero is the beginning. The end is the first frame to omit. To remove a passage in the middle, enter its first frame as the end, choose **Split at End**, then set the new row’s start to the first frame you want to keep. **Remove Passage** drops a row from the output.
3. Choose an **Output method**. **Stream copy** copies compressed packets without re-encoding. The inputs must have compatible formats and decoder settings. Each row shows your requested start and end, the frames AUdit can use and the difference in parentheses. For example, **48125 → 48064 (-61)** moves the join 61 frames earlier. Select a passage to check its start in the output and the total length. At internal joins, separate passages round inwards to whole packets. Adjacent passages from the same source share a boundary. Outer trims use encoder delay and padding.
4. To use the exact frames you entered, choose **Full re-encode** to encode in the first file’s format or **Exact PCM (WAV)** for decoded 32-bit floating-point audio.
5. **Chapter at each start** inherits the marker setting from File Merger. Enter a **Chapter title** for each passage. The output retains other chapters within the passages and omits other tags and artwork. Choose **Save New File…** and give the output a new name. Check the joins and seek near the end in the player you’ll use.

**If you’re removing private speech, use Exact PCM (WAV).** A stream copy can retain audio outside the playback interval. For example, MPEG-1 Layer III may need compressed data from preceding packets to decode the first packet of a passage. Some players expose final AAC padding or interpret joins differently.

![Two adjacent AAC passages share a packet boundary and retain all 96,000 frames.](images/trim-join.png)

### Split at markers

To make a set of files from one waveform, place markers with **View → Markers**. Put at least one marker between the start and end of the sound.

1. Choose **Tools → Split at Markers…**. Check the section starts, lengths and filenames.

   ![Split at Markers lists two sections and their numbered output files.](images/split-markers.png)

2. Choose **Output encoding** and set the options in **Encoder Settings…**. **Review Sequence…** lets you change each **Title**, **Output name**, order and **Gap after (frames)**. Leave the name empty for automatic numbering. Use **Play Next Join** to check the boundary. Choose **Use Sequence** to keep the changes or **Close** to discard them.
3. Choose **Export Sections to Folder…**. The frame at a marker starts the next section. Any added silence goes at the end of that section’s file. With text tags enabled, each file includes its title and number.

![The section editor with its title, gap, output name and join controls.](images/sequence-split.png)

The tool uses the audio and markers as they were when it opened. If you move a chapter marker, open the tool again. The source stays open for more edits.

### Copy tracks from an audio CD

Insert the disc and choose **Tools → Read Audio CD Tracks…**. Click **Refresh**, select the disc under **Audio CD** and click **Add CD Tracks…**. Choose the tracks you want. Use **Remove** to exclude a track. The steps, recipes and encoder settings work as in [Batch Processing](#process-a-folder-of-recordings). Choose **Process to Folder…**, check the tracks in **Review Batch** and click **Write Ready Files** to write one file per ready track. If the disc is missing from the list, check that it appears in Finder and click **Refresh** again.

## Measure levels and compare files

Choose **Analysis → Amplitude Statistics…** to measure the open waveform, including unsaved edits. Under **Analyse**, choose **Selection** or **Entire File**. AUdit uses the whole file if the selection is empty. The tool reads the audio and selection as they were when it opened. Reopen it after editing to refresh the measurements.

![Amplitude Statistics for the selected passage, with peak, first peak time and RMS rows for each channel.](images/amplitude.png)

- **Peak** shows the largest absolute sample level in dBFS. **First peak at** shows the first time and frame it reaches that value. **RMS level** measures sustained signal energy. Digital silence reads −∞ dBFS.
- **Minimum sample** and **Maximum sample** show the most negative and positive samples. **Mean / DC offset** shows the signed average. If the mean stays away from zero, check it with Remove DC Offset or Offset.
- **Samples at or above full scale** counts samples with a magnitude of 1 or more. A full-scale sample alone doesn’t establish that the audio clipped. Listen around the peak and inspect the waveform. **Nonfinite samples** appears when the file contains invalid sample values.

To compare saved recordings, choose **Tools → Compare Files…**. Choose **First file** and **Second file**, then click **Compare**. Start with **Sample rates**, **Channels** and **Lengths (frames)**. If the rates and channel counts match, check **Different samples in common range**, **First difference**, **Channel** and **Maximum absolute difference**.

For example, after a lossless conversion at the same sample precision, check that the lengths match and the number of different samples is zero. Two files can have identical samples over their common range and still differ in length. Filenames and tags don’t affect this comparison.

## Set playback speed and measure wow and flutter

Play a steady test tone from a record or tape into a line input on your interface. For phono-level outputs, put a phono preamp between the turntable and interface. Choose **Analysis → Speed and Wow & Flutter…**. You can measure a hardware input with no document open. Allow microphone access if macOS asks.

### Align two recordings of the same performance

Select the audio to move in a waveform, or put the playhead over an unlocked project clip. Choose **Analysis → Align Recording…**. In a project, choose another clip under **Reference**. **Choose File…** lets you use a separate recording in either editor. Pick a **Channel** and a **Reference channel** that carry the same sound.

Set **Search ± (s)** to cover the expected time difference in either direction. Set **Interval (s)** to the spacing between checks. **Minimum confidence** runs from 0 to 1. At 0.55, a match below 55% starts out excluded. Choose **Match Audio**. AUdit compares short sections at the start, along the recording and near the end. Each row pairs a source frame with a reference frame. The difference can be a fraction of a sample. Drift in parts per million (ppm) describes how the difference changes over time.

![Align Recording with two reliable matches and one uncertain match excluded.](images/alignment.png)

Review the confidence percentages. Silence and repeated sounds can give ambiguous matches. The graph plots delay in frames. Squares mark excluded anchors. Click a point or select its row to see the source and reference frames. A positive drift means the delay increases over time.

Choose **Weak matches** under **Review** for the lowest confidence first. You can also show **Excluded**, **Manual** or **Inverted** points. **Check these** includes weak, excluded and inverted matches. **Previous Suspect** and **Next Suspect** step through them across pages and return to **All points**. To jump to a particular part of the recording, enter a **Source frame** and choose **Find Nearest Point**. **Loop at point** repeats up to a quarter of a second on each side of the selected point when you play a preview. Turn **Use** on or off to include or exclude a row. AUdit selects **Invert polarity** if most reliable matches have opposite polarity. Listen to **Play Original**, **Play Reference** and **Play Corrected** before deciding whether to keep it on.

To place an anchor yourself, enter **Source frame** and **Reference frame** and choose **Add**. The frames count from the beginning of each clip or selection. Select a row with the arrow keys to **Update** or **Remove** it. AUdit flags a duplicate frame or a pair of anchors that would reverse time or move outside the 25% to 400% speed range. Correct the fields and try again. **Clear** removes all points. **Undo** and **Redo** step through your changes, including a measurement or a change of reference. If you measure again, choose **Keep Manual Changes and Merge** to preserve your edits, exclusions and removals, or **Replace All Points** to start again. One active anchor sets a constant offset. Two or more correct drift between the anchors and extend the nearest rate to either end.

**Apply** changes all channels together. In a project the clip moves relative to the reference. With a reference file, the file’s first frame corresponds to the start of the clip. In a waveform, the selection starts at reference frame zero. A later start adds silence. Check the start, end, length and offset in frames and seconds. AUdit lists overlapping clips or tells you how far any following audio will move.

If a correction would cut off the start, check the number of source frames at risk. **Apply** stays unavailable until you choose how to handle the lead-in. **Keep lead-in and shift later** preserves the audio and shows how far the alignment moves. **Discard lead-in to align** trims those frames to keep the timing. Play the correction again after choosing. **Cancel** leaves the original alone.

### Correct a transfer that changes speed

Select a passage or place the playhead over a project clip. Choose **Analysis → Restore Speed…**. If the recording has a continuous tone of known pitch, select its **Channel**, enter the intended frequency under **Reference (Hz)** and choose **Measure Tone**. Use a steady reference throughout the selection. Music alone won’t give a reliable speed measurement.

![Restore Speed with a gradual change from 101 to 99 percent.](images/restore-speed.png)

For manual correction, enter a **Source frame** and **Speed (%)**, then choose **Add**. Enter the speed of the transfer. For example, 102 means the recording plays 2% fast. AUdit lengthens it to bring the pitch down. A single point gives a constant correction. Between two points the speed changes gradually. Use **Update** or **Remove** on a selected row, or **Clear** to start over.

For more than 200 points, use **Previous Page** and **Next Page**. To jump to a point, enter a **Source frame** and choose **Find Nearest Point**. The fields show the frame and speed of the closest point. Changing the page doesn’t change the correction. The graph plots the page in time order. Click a point to select it or use the arrow keys in the list. **Review → Manual** shows your own changes. **Check these** shows speeds at least five percentage points from 100% or a change of at least one percentage point from the preceding point. Use **Previous Suspect** or **Next Suspect** to visit those points. **Loop at point** repeats the half-second passage around the selection, shortened at the ends.

Two speed points can’t occupy the same frame. **Undo** and **Redo** work inside the window. When measuring again, choose **Keep Manual Changes and Merge** to keep your edits and removals or **Replace All Points** to use the new measurement alone.

**Play Corrected** renders all channels with the same timing and measures the result again when a reference tone is present. Compare the average speed and RMS variation before and after. **Play Original** plays the uncorrected passage. Choose **Stop** to end playback, **Apply** to keep the result or **Cancel** to discard it. The corrected passage can have a different length.

### Choose an input and adjust speed

1. Under **Source**, choose **Input Device**. Choose the **Device** and **Input channel** that carry the tone. Choose **Refresh Inputs** after you connect an interface.
2. To use a project’s input route, open the tool from that project. Choose **Source → Project Track**, then choose a **Track**. Set its input in **Track Settings… → Recording → Input**. AUdit can use hardware, system audio and app audio. Allow system audio recording if macOS asks. You can use a disarmed track. The tool reads the input before track gain and effects. For a route with more than one channel, choose **Input channel**. Choose **Refresh Inputs** if you change the track’s route.
3. Set **Reference tone** to the frequency on the test record or tape. Choose **1 kHz**, **3 kHz**, **3.15 kHz** (the default), **6 kHz**, **10 kHz** or **Custom**. For **Custom**, type a **Custom frequency (Hz)** of 200 to 50,000 Hz. It must be at or below 45% of the input sample rate.
4. To see an RPM estimate, enter a **Nominal speed (RPM)** above 0 and up to 100,000. For 33⅓ RPM, enter 33.333333. AUdit scales that speed by the measured frequency divided by the test frequency. Leave the field blank to hide the RPM estimate.
5. Play the tone and choose **Start Live Reading**. Read **Live frequency** in hertz. VoiceOver reads the value by name. Check **Speed error** and the **Speed** estimate if you entered an RPM. A positive error means the machine runs fast. Adjust the machine until the frequency is close to the reference and the error is close to zero. Choose **Stop** to free the input. Read the last value in **Last live frequency**.

### Capture variation over time

1. Set **Measurement method** and **Weighting**. They start at **RMS** and **Standard 4 Hz weighting**. When you pick a named method, AUdit sets its suggested tone and weighting. Change either to match your test media or check a different band.
2. Set **Capture duration (seconds)** to 1 to 120. It starts at 30. High input rates can limit the length. **NAB average-responding RMS** needs at least 10 seconds. **AES6 / IEC 2-sigma** needs 5 or more. **JIS square-law RMS** needs 2 or more. A longer, clean stretch helps you see slow changes and compare points on the tape or record.
3. Stop the live reading. With the tone playing, choose **Capture Sample**. Use **Cancel Capture** to end it early. When the run ends, read **Last sample mean frequency** and **Speed error**. Speed error compares the mean frequency with the reference. Wow and flutter measure how much speed varies around that mean.

   ![A completed 30-second measurement from Demo Interface. The mean frequency, speed error and estimated RPM appear above the Last Sample results.](images/speed-wow-flutter.png)

4. Read **Last Sample** for the chosen method’s result. It also shows **Unweighted RMS**, **Weighted RMS (WRMS)** or **Filtered RMS**, **Wow RMS**, **Flutter RMS**, **Filtered peak**, **Filtered peak-to-peak**, **Tone level** and **Mean frequency**. If AUdit loses the tone, check the input, pitch and level and try again. If you see full-scale samples, turn down the input gain and take a new sample.
5. Set **Report format** to **HTML** (the default) or **CSV**. Click **Export Report…**, choose a folder and click **Export**. Open the HTML in a browser or import the CSV into a spreadsheet. Both include the settings, summary and measurements over time. Capturing a sample leaves the document’s tracks and edits untouched.

### Compare weighting and measurement methods

Weighting determines how much each rate of speed fluctuation contributes to the result. For example, a 4 Hz fluctuation makes the pitch of the test tone rise and fall four times a second.

- **Standard 4 Hz weighting** gives changes near 4 Hz the most weight. Choose **RMS** with this weighting for weighted root mean square (WRMS). **Unweighted** measures about 0.5–200 Hz. To check each band on its own, use **Wow only** (0.2–6 Hz) or **Flutter only** (6–200 Hz). The tone or input rate can lower the top of the band. Read **Modulation bandwidth upper limit (Hz)** in the report. [CCIR Recommendation 409-1, weighting table](https://search.itu.int/history/HistoryDigitalCollectionDocLibrary/4.277.43.en.1006.pdf)
- **RMS** measures sustained variation through the capture. **Peak** gives the largest absolute change around the mean. **Peak-to-peak** measures from the lowest to the highest.
- **IEC / DIN / CCIR quasi-peak** uses a 3.15 kHz tone. It estimates how the meter rises and falls. BS 4847 and IEEE 193 / ANSI S4.3 belong to this group. **AES6 / IEC 2-sigma** also uses 3.15 kHz. It estimates the level that about 5 percent of timed peaks exceed. [IEC 60386](https://webstore.iec.ch/en/publication/2015), [IEC 60386 Amendment 1](https://webstore.iec.ch/en/publication/2014), [AES6](https://www.aes.org/publications/standards/preview.cfm?ID=15), [BS 4847](https://knowledge.bsigroup.com/products/method-of-measurement-of-speed-fluctuations-in-sound-recording-and-reproducing-equipment)
- **NAB average-responding RMS** uses a 3 kHz tone. It averages rectified changes and applies the response of a volume-unit meter to estimate peaks that recur. It reports RMS for a sine wave change. **JIS square-law RMS** also uses 3 kHz. It squares the changes before it averages them and measures over a longer time. [NAB reel-to-reel standard](https://www.worldradiohistory.com/Archive-NAB-Publications/NAB-Standards-Magnetic-Tape-Recording-1965.pdf), [Audio Precision System Two manual](https://www.audioprecision.com/fileadmin-ap/technical-library/APWINforSystemTwoUserManual20.pdf)

The named methods estimate what those meters would read. To compare two runs, use the same test media, tone, input, method, weighting and length. To set keys, search **AUdit → Keyboard Shortcuts…** for **Speed and Wow & Flutter**. You can assign the menu command or the window controls. **Stop or Cancel** follows the task that is running.

## Expression Evaluator

Choose **Tools → Expression Evaluator…** to generate audio or process a selection. AUdit evaluates the formula for each sample. For **Destination → New Sound**, set **Duration (seconds)** up to 24 hours, **Sample rate (Hz)** from 1 to 384,000 and **Channels** from 1 to 32. To process existing audio, select a passage in a waveform, choose that waveform as the destination and check the edit channels.

1. Enter a **Formula** or choose **Load Preset → Sine Tone**, **White Noise** or **Half Volume**. **Constant x**, **Constant y** and **Frequency f (Hz)** start at 0, 0.25 and 440. Reset any of them with the arrow beside the field. To make a one-second 440 Hz sine at quarter amplitude, choose New Sound and set its length, rate and channel count. Use `y*sin(2*pi*f*t)`.

   ![Expression Evaluator set to New Sound with the sine formula and its amplitude and frequency constants.](images/expression.png)

2. To read a span in another open document, mark that source audio. Use **Insert Source** to add a numbered expression such as `wave2(n)`. It reads from the start of that document’s marked range. If you need more channels than the source has, AUdit uses its last channel for each extra channel.
3. Choose **Preview** to hear up to the first five seconds. Choose **Stop Preview** to stop. **Create Sound** opens the new sound. **Apply to Selection** replaces the marked sound in the destination. You can undo that edit. A syntax error appears below **Formula** and prevents preview and processing until you correct it. If the formula produces a nonfinite sample, AUdit reports the frame and channel.
4. To keep the formula, enter a **Preset name** and choose **Save Preset**. AUdit asks before replacing a formula with the same name. To remove a saved formula, choose it from **Load Preset**, click **Delete Preset** and confirm. You can change x, y and f when you use the formula again.

### Formula reference

- **n** is the frame in the marked destination, starting at 0. **N** is the length in frames. **t** is the time in the document, in seconds. **T** is the time per frame, and **sr** is the sample rate. **ch** is the channel, starting at 1. **pi** is π. Use the case shown. For example, `n` and `N` have different meanings.
- **wave(index)** reads the destination at the nearest frame. At a frame the formula has already processed, it reads the result of the formula. **wave2(index)** and other numbered sources read the marked audio in their source. An index outside the range returns zero. To feed earlier samples back in and create echoes 0.1 seconds apart, try `wave(n)+0.25*wave(n-0.1*sr)` on a passage with room for the echoes to fade.
- Use **+**, **−** (type a hyphen), **\***, **/**, **%** and **^** to add, subtract, multiply, divide, take a remainder or raise to a power. **<** and **>** compare values and give zero or one. Use parentheses to group terms. Use radians with **sin**, **cos**, **tan**, **asin**, **acos**, **atan**, **sinh**, **cosh** and **tanh**.
- **abs** gives the absolute value. **sqrt** gives the square root. **exp** gives the natural exponential. **log** gives log base ten and **ln** gives the natural log. **sgn** gives the sign. **int** rounds towards zero.
- **step(v)** gives 0 for a negative v and 1 in other cases. **limit(v)** keeps v between −1 and +1. **rand(v)** picks a random number from 0 up to but excluding 1 and multiplies it by v. **db(v)** changes an amplitude magnitude to decibels. **idb(v)** changes dB back to a multiplier. For example, `wave(n)*idb(-3)` turns the samples down by 3 dB.

## Type a voice track or transcribe a waveform

Choose **Tools → Speech Converter…**, then set **Conversion** to **Text to Speech** to create a new waveform from a script.

1. Type in **Text to speak**. Choose **Voice language** and a **Voice** or leave **System default**. Set **Speaking rate** and **Volume**. Open **Additional Options** for pitch, intonation and punctuation. Use **Preview** to hear the beginning of the script. **Stop Preview** or editing the text stops playback.
2. Click **Create Sound** and play the result to check pronunciation and timing. Edit or save it, or copy it for the **Voice Over** effect. For the preview length, punctuation choices and inserting speech at the playhead, see [Generate text to speech](#generate-text-to-speech).

   ![Speech Converter with Text to Speech and Audio to Text conversion choices, voice and speaking rate controls, and a text area.](images/speech-tool.png)

Choose **Presets** to reuse [text to speech settings](#generate-text-to-speech) with the current script. **Starting Values** restores Speech Converter’s initial voice and controls.

To transcribe a recording, open the waveform and choose **Analysis → Transcribe Audio…**. Alternatively, open **Tools → Speech Converter…** and set **Conversion** to **Audio to Text**.

1. Choose **Audio → Selection** or **Entire File**. Pick a **Language** and choose **Transcribe**. The tool captures the sound when you open it, including unsaved edits. It uses speech recognition on the Mac. macOS can ask to download the language. An older on-device recogniser may need Speech Recognition permission and a temporary mono file in the scratch folder.
2. Check and edit the **Transcript**. Use **Copy Transcript** to put it on the system clipboard or **Save Text…** to write a UTF-8 file. For timed subtitles or to search a transcript and find a spot in the audio, choose **Analysis → Timed Captions…**.

## Find, hear and edit passages with Audio Analysis

1. Open a sound or project. Choose **Analysis → Show Analysis Pane** or click the analysis button in the toolbar. The pane opens beside the waveform or timeline. In a narrow or short window, it moves below the editor. This strip has buttons to move through findings and hear them, plus a **Finding actions** menu. In a short window these fit on one line. Point to a finding or read it with VoiceOver to get the full title and time. To use the strip at any size, turn on **Always place analysis below the editor** in **Settings → Editing → Analysis**.
2. Check **Analysis source**. In the strip, open **Finding actions** and choose the submenu for the current source. If you’ve selected one track, AUdit starts with that track. With several selected, it starts with the project mix. In a waveform, AUdit starts with the selected channel if there’s just one, or all channels otherwise. A partial selection turns on **Marked range**. Changing the analysis source or range leaves the edit target alone.
3. Choose **Run Analysis** and pick a task. You can also choose **Analysis → Run Analysis** or assign a key to the task in Keyboard Shortcuts. A menu command can open the pane and start the run at once. **Cancel** stops the run and keeps past results.

   ![Analysis pane beside a stereo waveform, showing three findings and the first spoken passage selected.](images/analysis-pane.png)

4. Select a finding to read its time and what AUdit found. A violet bracket marks the span on the waveform, overview or track lanes. When you zoom out, a short chevron marks a span too small to draw. The playhead, edit channels and brackets stay in place as you browse. Choose **Audition** to hear the span. Choose **Select Range** to set the brackets. In the strip, find **Select Range** under **Finding actions**.

If the list is empty, try **Clear Filters**. To check a completed run, choose **Finding actions → Analysis Status…**. The status includes any error, such as a speech or sound service that failed to start.

In **Settings → Editing → Analysis**, use **Show finding ranges on waveforms and tracks** to control the violet bracket. **Announce completed analyses** lets VoiceOver read the result when the document’s analysis pane or window is active.

Choose **Analysis → Open Analysis Window…** for the full list, captions, playback history, graphs and requests. The pane and window share the source, filter and selected finding. **Focus Analysis Pane** opens or focuses the pane. In the wide pane, it puts focus on the list if you have selected a row. Choose **Analysis → Return to Audio Editor** to go back to the waveform or lane. Hiding the pane also returns focus. Close the last view to stop the run and playback. Open it again to see the results you had.

Open the context menu on the waveform or track lane. From there you can show or hide the pane and open captions. You can also describe the marked sound or find sounds like it. In a lane, the command uses the track you clicked. An example needs at least half a second of marked sound and room for a match on one side. For a waveform with several channels, use one channel or all of them for context analysis. You can choose one channel in the pane’s source menu.

### Speech, sounds, searches and captions

- To find words, choose **Transcribe Speech** and **Run**. Enter a word or phrase in **Find words or filter findings**. **Show → Word** reads the word times from the transcript. Use **Find Repeated Takes** to look for the same words in more than one spot. Listen to each take before you choose one. If you fix the text of a caption, it keeps its span. Searches use that span until new word times are available.
- To keep speakers apart in an interview, select their microphone tracks and run **Transcribe Selected Tracks**. Give the tracks names you can tell apart. AUdit labels the results and captions with the track names. **Show → Speaker or track turn** shows each microphone’s spans, including where they overlap. Captions can overlap too. If voices share a mic, the recogniser cannot tell which speaker is which.
- To mark speech and gaps with quiet background sound, run **Speech and Room Tone**. **Recognise Sounds** uses Apple’s sound classes for events such as laughter or typing. Type an event name to filter the list. A finding can include other sounds near the event. Listen with time on each side before you place either bracket.
- To find repeats of an example, mark at least half a second and run **Find Similar Sounds**. AUdit searches the rest of the source. Run **Match a Reference Recording** to pick a file. AUdit checks local Shazam signatures to find parts that use that sound.
- To search by subject, choose **Find a Topic**. Enter a phrase in **Topic to find** and press **Return** or click **Run**. The closest matches appear first. The topic field keeps focus when you press Return, so you can type another phrase while AUdit searches. The findings filter retains its text and selection. If macOS lacks a language model for related words, you can still search for the words themselves.
- To get chapter names, run **Suggest Chapters**. Apple Intelligence works on the Mac and proposes names from numbered parts of the transcript. Each name comes with the text it came from. Select a chapter and use **Name Finding…** to change its name. Add markers one at a time or choose **Add All Shown**. AUdit keeps markers that are already at the same frame.
- Choose **Analysis → Timed Captions…** to [correct, translate or export captions](#correct-translate-and-export-timed-captions). You can also [select words to edit the recording](#edit-by-selecting-words-and-compare-repeated-takes).

![Find a Topic with a single result for the submitted phrase running late.](images/topic-search.png)

In **Captions**, tab to **Start frame** and **End frame**. Each counts from frame zero of the source. The end is excluded. Enter frames, seconds such as 1.5s, or a time such as 0:01.5. Use + or − to offset the original field value. Check the converted times below the fields. **Set Bounds** becomes available when you change the timing and both frames are valid. The end must follow the start and stay within the caption’s source. Choose **Set Bounds**, then **Audition Caption** to hear the result. Focusing the same text field again with a shortcut preserves the insertion point and selected text.

![The selected guest microphone caption starts at frame 1000 and ends at frame 4000. Set Bounds is dimmed because those times have been applied.](images/caption-bounds.png)

### Navigate and edit findings

Select a row and choose **Audition** to hear it with context. Use the menu to loop the span or turn on **Focus on Dialogue** for mono or stereo. That keeps the speech band and turns down the stereo side signal. To change the edit, choose **Move Playhead**, **Set Start**, **Set Finish** or **Select Range**. If a new start falls past the old finish, the selection goes to the end of the document. If a new finish falls before the old start, it starts at frame zero.

In **Edit Range**, choose **Cut Finding Audio**, **Silence Finding Audio** or **Censor Finding Audio…**. These target the finding. In a project, choose an editable track or a finding with a track label. Use the document’s Undo to reverse an audio edit.

In the list, VoiceOver rotors group speech and words, speakers and tracks, sound events, music sections and recording faults. Rows give the time, channel, source and confidence where known. Open **Analysis → Findings** to see which commands you can bind to keys. **Add Marker Here** marks the playhead. **Add Marker at Finding** marks the selected finding.

To use a finding in the macOS Shortcuts app, add AUdit’s **Use Audio Finding** action. For **Action**, choose **Next finding**, **Previous finding**, **Audition finding**, **Select finding range**, **Add marker at finding** or **Stop audition**. **Audition Next Finding** moves and plays in one step. **Add Marker Here** uses the playhead and starts with **Name → Marker**. Change the name if you want. Open the AUdit document you want to use. Have an analysis result ready for actions that use a finding.

### Review findings in the editor

Choose **Analysis → Findings → Show Findings Lanes**. The filtered results appear below the waveform or the tracks they affect. Mix findings appear under tracks you can hear. The top stroke means **To Review**, the middle means **Keep**, and the bottom means **Repaired**. Click a stroke to select and highlight the finding. Use **Previous Finding** or **Next Finding** to move by key. This leaves the playhead, brackets and edit target in place.

1. Open **Analysis → Findings → Review Status**. You can also use the finding’s context menu or **Finding actions → Review Status** in the pane.
2. Choose **Mark Finding for Review**, **Keep Finding** or **Mark Finding Repaired**. New findings start as **To Review**.
3. Choose **Review State → To Review** in the Analysis window. **Accept** marks the row **Keep**. **Dismiss** marks it **Dismissed** without deleting it. **Skip** leaves its status unchanged. Each moves to the next unresolved finding in the filter, returning to the beginning if necessary. The position and unresolved count refer to the visible list.
4. To review a decision, choose **All States**, **Keep**, **Repaired** or **Dismissed**, select the row and choose **Revisit**. **Undo Decision** restores the previous status, filters and selection if the decision was the last analysis change. Use **Clear Filters** to see all results.
5. The pane’s **Finding actions** menu also has **Skip Finding**, **Undo Decision** and **Review Status → Dismiss Finding**. After applying a clipping repair, AUdit looks for the next unresolved finding whose audio still matches. Undo the repair in the audio editor.

![The review list shows the current position and number of unresolved findings, with controls for accepting, skipping, dismissing and revisiting them.](images/analysis-finding-review.png)

### Save an analysis with a project or in a separate file

To keep one set of results with an editable project, choose **Analysis File → Store Analysis in Project**, then save the project. This replaces any previously stored analysis. Caption and transcript text is readable by anyone who has the project.

**Open Project Analysis** selects the saved source track and channel and checks the audio. If it has changed, restore the corresponding arrangement first. **Remove Project Analysis** detaches the saved results. Save the project to make the removal permanent. The results in the open window and previously shared copies are unaffected.

For a separate file, choose **Analysis File → Save Analysis…**. The file includes criteria, measurements, review decisions and readable caption text. Choose the same track, channels and processing stage before using **Open Analysis…**. AUdit checks the samples, rate, length and channel count. Keep the original audio if you export a lossy copy. The **Undo** and **Redo** items in **Analysis File** name the change they affect on the current source.

AUdit retains findings and their review states where the audio still matches. A repair or a change to clip gain can invalidate findings on that clip. Adjusting automation or soloing a return can invalidate mix measurements. Changing a send leaves the isolated source track’s results intact. Repeat the analysis if the audio, processing or timing has changed.

The analysis file stores review states. The audio file or project stores document markers. Use **View → Markers** to select a marker interval or move a bracket. Spoken positions can include both project and track marker names.

### Finding commands in the menu bar

Mark an example and choose **Analysis → Find Sounds Like Selection** to find another copy of that sound. In **Analysis → Findings**, use **Move Playhead to Finding** to go to the start of a result. **Set Start at Finding** and **Set Finish at Finding** move one bracket. **Select Finding Range** moves both. **Add Marker at Finding** marks the result. **Add Marker Here** uses the playhead.

### Music, quality and playback review

On macOS 27 or later, run **Musical Structure** on the whole sound or a selection. The results can include beats, bars, tempo, keys, sections, phrases, segments, vocal and instrument activity, pace and loudness. Select a numbered section and choose **Name Finding…** to rename it. Use **Analysis → Music → Add Markers at Section Boundaries** to add markers for all the sections. Choose **Edit → Undo** to remove them in one step.

Choose **Analysis → Music → Next Downbeat**, **Next Musical Section** or **Next Vocal Entry** to jump ahead. AUdit can locate the last downbeat even if the end of that bar is unknown. **Select Four Bars** requires four complete consecutive bars. Use a playback button set to repeat the selection to loop those bars. **Loop This Musical Phrase** repeats the phrase at the playhead.

Run **Recording Quality** to check for possible clipping, digital dropouts, sustained channel imbalance, quiet passages and level changes. The report gives positions in sample frames. If you’ve already analysed speech activity or transcribed the recording, AUdit can identify dropouts during speech.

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

For recordings with Apple Audio Mix metadata, [open the original recording and its speech and ambience stems](#use-spatial-stems-from-a-compatible-recording). For an ordinary stereo recording, use **Focus on Dialogue** to hear speech more clearly during an audition.

### Recording history, settings and plug-in displays

AUdit normally keeps levels, markers and warnings with each take. To add word times and sound labels, turn on **Live captions and history while recording** in **Settings → Editing → Analysis**. Install a speech language for live text. In a multitrack take, AUdit takes caption audio from the selected armed track, or the first armed track if none is selected. Each armed input provides its own levels. Live text may change before it is final. Saved captions and sounds appear in Analysis.

Go to **Settings → General → Recovery → Review Recoverable Takes…**. Select a take and choose **Recording History…**. Filter the events or select one to hear it. The history stays with the take.

Use **Analysis** settings for audition length, Dialogue Focus, detector thresholds, search limits, languages and caption delivery. Search by the control name to change or reset it.

### Check which audio a result describes

The line above the results identifies the source, track or mix, time range, channels, processing stage and revision. The revision is a short identifier for the audio AUdit measured. **No saved criteria** means the row has no stored recipe, for example a caption added by hand.

1. Choose **Run Details…**. Select a run to read the original frame numbers, result count, measurement summary and saved criteria. The end frame is excluded.
2. **Current** refers to this revision. **Historical** means the original passage still has a known location on a different revision. Choose **Select Passage** to mark it. AUdit shows the new frames if it moved.
3. For **Needs reanalysis**, mark the material in the editor and choose **Run on Marked Range**. **Repeat** uses the original passage where it can still be identified. Both use the current settings and flag a change in criteria. A similar-sound search uses the mark as its example and searches the whole source. To repeat a reference match, choose the reference file again.
4. In **Measurements → Loudness and True Peak**, check **Target** against the integrated reading. Adjust the mix if needed and measure again. Setting a target never changes the audio.

![Analysis Runs lists the source and criteria for a recording quality check, with controls to select the passage or repeat the check.](images/analysis-runs.png)

For example-sound matching, set **Sound similarity processing** to let Core ML choose, or use CPU only, CPU and GPU, or CPU and Neural Engine. Apple chooses how its other analysers run. Open **On-device availability** to check the speech language, translation pair, Apple Intelligence and media framework support. AUdit uses Apple’s built-in tools on the Mac. Speech and translation may need language files managed by macOS. Chapters and command requests need Apple Intelligence and a supported language.

Open an Audio Unit or VST3 vendor editor and click **Read Plug-in Display** in the title bar. For an Audio Unit, you can also choose **Effects → Read Plug-in Display**. AUdit recognises the text on screen and labels it as inferred. You can select or copy the text. Check exact values against the published parameters or the vendor’s accessible controls.

## Work through the Analysis window

Choose **Analysis → Open Analysis Window…**. In a project, use **Source** to choose **Project mix** or a track. Under **Channels**, choose **All**, **Left**, **Right** or a numbered channel. Turn on **Marked range** to analyse the passage between the brackets. If a command asks you to transcribe the passage first, transcribe it and try the command again. Choose **Back to Editor** to move keyboard focus back to the document.

![Audio Analysis window showing its five tabs and a Loudest Passage result in Findings.](images/analysis.png)

### Findings and commands on an individual result

1. Choose **Findings**. Pick a method in **Analysis**, set **Marked range** if needed, then choose **Run**. From the pane, **Run Analysis → More Analyses…** opens these controls. Use **Cancel** to stop a run. Look beside the status indicator for the result or error.
2. Enter a word or phrase in **Find words or filter findings**. Use **Show** to narrow the results by kind. The count is for the rows shown. **Clear Filters** clears both choices. Choose **Word** to find timed words. For a quote, search for words that stand out and play the result before you place a bracket. **Next Finding** and **Previous Finding** move through the rows shown.
3. Select a row and check its time, kind, title, detail and confidence if shown. Its main action plays the finding. **Audition Finding** plays the selected row. **Audition Next Finding** moves on and plays. Use **Stop Finding Audition** to stop. Use the **Audition** menu for **Loop Finding** and **Focus on Dialogue**. Dialogue focus affects what you hear in supported mono or stereo audio. It leaves the source audio as it is.
4. Open the row’s context menu or use the buttons. Choose **Move Playhead**, **Select Range** or **Add Marker**. Click the arrow by Select Range to open **Edit Range**. Choose **Set Start**, **Set Finish**, **Select Range**, **Cut Finding Audio**, **Silence Finding Audio** or **Censor Finding Audio…**. For example, find a cough with Recognise Sounds and listen to it. Check the mic and choose Silence Finding Audio to keep the timing. For a mix finding, pick an editable track or a finding with a track label before you edit.
5. Open **Add Markers**. Use **Add Selected Marker** for one row. To rename a section, segment, phrase or suggested chapter, choose **Name Finding…**. Enter the **Finding name** and choose **Rename**. **Add All Shown** adds a marker for each visible row. AUdit leaves existing markers in place. For chapters, filter to chapters and check the names before you add them. Choose **Edit → Undo** to remove the batch. To mark the playhead, choose **Analysis → Findings → Add Marker Here**.

### Edit by selecting words and compare repeated takes

Choose **Analysis → Timed Captions…**. Transcribe speech or open a saved speech analysis, then turn on **Continuous Transcript**. Select text by dragging or using Shift and the arrow keys. With VoiceOver, interact with **Continuous transcript** first. Use the Find bar to locate a phrase.

**Link words and audio selection** starts on. Turn it off to select and copy text while keeping the current audio selection. Turn it back on to follow the marked range. Check the track names above the controls before staging an edit or choosing **Move Passage**. Moving a passage changes the project immediately. Choose **Edit → Undo Move Spoken Passage** to reverse it.

1. Select one or more words. The editor marks their audio, including any gaps between them. If word times are unavailable, selecting part of a caption marks that whole caption. Bracket a range in the editor to highlight the corresponding words. A speaker name alone selects no audio.
2. Choose **Play Words** to hear the passage and **Stop** to end playback. For a phrase from one track, **Find Takes** searches across captions. Choose a match by start time under **Takes**, then click **Select Take** to mark it. When there are at least two matches, **Compare at Matched Level** plays them in sequence. It matches RMS levels and leaves peak headroom for the preview only.
3. To change one timed word, select it, enter **Correct spelling** and choose **Correct Text Only**. In an untimed caption enter the whole corrected line. Check the translation again after a correction. Turn off **Continuous Transcript** to return to the caption table.
4. To change the recording, check the marked frames and selected microphones, then use **Stage Cut** or **Stage Gain**. Existing linked track selections remain selected when they include the speaker. **Review Staged Edits…** lets you check the proposal and adjust gain before applying it. Save the analysis before changing audio if you need the original transcript.

5. To rearrange speech in a project, select the linked tracks and choose **Both Channels**. Select the words to move. In **Insert before frame**, enter the destination on the original timeline or click **Use Playhead**. The destination must be outside the selected passage. Click **Move Passage**.

AUdit moves the entire span on every selected track, including pauses, overlaps and automation. Project markers and named ranges move with the audio when all tracks are selected. If the move splits a sentence, intact timed words follow their audio. Recheck captions that have no word timings.

![The words “Move this” selected in a project transcript, with the destination set to frame 700.](images/transcript-move.png)

![Continuous Transcript with the second occurrence of Start selected and two matching takes available for comparison.](images/continuous-transcript.png)

### Correct, translate and export timed captions

1. In **Captions**, choose **Transcribe Speech** or **Recognise Sounds**. In a project, you can also choose **Transcribe Selected Tracks**. Set **Marked range** before you run the task to use just that span. Use **Generate Captions** once captions exist. Speech rows show the words, sound rows name the events and a track caption shows its **Source**.
2. Select a row and click **Audition Caption**. **Select Caption Audio** marks its sound in the editor. Use **Selection → Select Word Audio** for a timed word, **Find Marked Caption** to locate a caption overlapping the mark or **Set Bounds to Marked Range** to apply the timing. A caption must stay inside its track or recording.

   Edit **Original caption** or choose **Alternative wording**. Changing the original clears its recognised word times and translation. It leaves the caption boundaries and audio unchanged. Use **Correct Text Only** in the continuous transcript to keep a timed word’s position.

   To change the timing, enter **Start frame** and **End frame**, then click **Set Bounds**. The end must follow the start and fit the recording. A track caption has to fit its track even in **Project mix**. Check the **End frame** help for the highest value. AUdit drops word times outside the new bounds. Use **Follow playback** to see the caption at the editor or audition playhead.
3. Set the source and translation languages in **Settings → Editing → Analysis**. Choose **Translate Captions** to draft a translation. Review each **Translation** field and correct it or enter your own wording. Sound names remain in brackets.
4. Choose **Export language → Original**, **Translation** or **Original and translation**. A bilingual spoken caption puts the original before the translation. Choose **Check Captions…**. **Show** filters the issues. Select a row or use **Previous** and **Next**. **Audition** plays the caption. **Show Caption** returns you to it for correction. The check uses the chosen language and includes any speaker labels.
5. Open **Export Captions** and choose **Preferred**, **SubRip (.srt)…** or **WebVTT (.vtt)…**. AUdit checks the file before saving. Choose **Export Anyway** to keep the wording and timing despite a warning, or **Close** to edit first. Supply any missing words or translations before exporting. Both formats use millisecond timestamps and a minimum length of one millisecond.

   ![Caption Delivery shows a short caption, excessive reading speed and an overlap. Each issue has its own row.](images/caption-delivery.png)
6. To keep editable captions, choose **Analysis File → Save Analysis…**. The same menu offers **Undo Correct Caption Text**, **Undo Change Caption Timing** or **Undo Change Translation**, depending on your last edit. **Redo** restores it.

### Playback, Measurements and Commands

- In **Playback**, find events in the order they happened. If the list is empty, run **Prepare Playback Review**. Play the document and watch or read the caption area as it follows the sound. Use **Show Current Event** for an active event. If there is no active event, **Show Most Recent Event** goes to the last one you reached. To hear an older event, select it and choose **Audition Event**.

![Measurements tab with Loudness and True Peak selected and the resulting loudness report.](images/analysis-measurements.png)

- In **Measurements**, choose **Measure Recording Quality** for the first run or **Measure Again** to repeat it. Turn on **Marked range** to limit the analysis to the selection. Use **Graph measurement** to switch between peak and RMS. The report below the graph gives times and channels. To investigate a sudden change, choose **Analysis → Measurements → Next Significant Level Change** and listen at that position.
- In **Commands**, type a request in **Describe an editing task** when on-device interpretation is available. Choose **Interpret Request** and read the proposal. **Perform Proposed Command** runs it and goes back to Findings. Ask to find words, a topic, a sound or a loud part in one channel. You can go to a downbeat or vocal entry, select bars or loop a phrase. You can also ask for chapter names, a description of the marked sound or a channel comparison. Some requests need music or speech analysis first.

### Use spatial stems from a compatible recording

1. Open **Analysis → Spatial Audio Mix…** and choose **Choose Recording…**. Pick the original with a spatial audio track and Apple Audio Mix metadata. You need a Mac that supports the framework.
2. Choose **Mix style → Cinematic**, **Studio** or **In Frame**. In **Output to audition or export**, choose **Original** for the unadjusted sound or **Adjusted Mix** for the new mix. **Removed Audio** is the original minus the adjusted mix. Choose **Foreground Speech** or **Background Ambience** for that stem. For Adjusted Mix and Removed Audio, type **Strength (%)** from 0 to 100 or use the slider in steps of five. The reset arrow returns to 100%.

   ![Spatial Audio Mix with a recording selected, mix style, strength slider and percentage field.](images/spatial-mix.png)

3. Choose **Audition** and **Stop** to compare. **Export Output…** saves the output with the chosen encoding. Give it a path separate from the source. For an editable mix, choose **Open Original and Stems as Tracks**. The new project has three aligned tracks. AUdit mutes Original so it does not double the sound of the speech and ambience together. Set the track levels, listen and save.

## Save and export

Choose **File → Save** or press **Command+S** to save the active document.

If another app changes the destination while you’re confirming a replacement or AUdit is writing the file, the save stops. Save your edit under a different name and compare the two files before deciding which to keep.

When you add tracks to a sound, a line above the tracks explains what each file keeps. For an existing audio file, **File → Save** becomes **Save Mix**. **Command+S** still uses that file. To keep the separate tracks and leave the original file alone, choose **File → Save Project As…**.

If you started with an untitled sound, **Save Mix or Project…** lets you choose the format and destination. **Save Mix or Project As…** lets you write to a different file. Choose an audio format for the mix or a project for the editable tracks. Wait for recording or a previous save to finish before starting another save.

![File menu after adding a track to an existing sound, with Save Mix, Save Mix or Project As and Save Project As.](images/menu-file-layered.png)

![Above the tracks, AUdit explains that an audio file stores the mix and Save Project As keeps the tracks.](images/layered-save.png)

If the save warning appears, check the filename before choosing an action.

- **Save Mix** writes the mix to the sound file. You can still edit the tracks in the open window.
- **Save Project As…** keeps the tracks, folders, effects and recording settings in a project. You can also choose **File → Save Project As…**. Later saves update the project package.
- **Cancel** goes back to the editor.

The prompt shows the output format, sample rate and channels. It gives the bit depth for lossless audio and identifies lossy compression. Check whether the format can carry your markers.

![Save Mix shows the destination, stereo WAV format, 24-bit precision and project alternative.](images/save-mix.png)

Leave **Save mix warning** at **Ask next time**, or choose **Skip for this project** or **Skip on this Mac**. AUdit remembers your choice only after a successful save. Save the project to keep a project choice. With the warning off, Command+S writes the mix. Closing a sound with unsaved layers still requires you to decide whether to keep the arrangement.

To bring the warning back, turn on **Warn before saving a layered sound as a mix** in **General** in the same settings window. A project choice takes precedence over the Mac setting.

A project mix normally has two channels. If the original file has more than two, AUdit asks before replacing it with a stereo mix, even if you turned off the earlier warning. Choose **Save Project As…** to keep the original sound file and the editable tracks.

A mono source can stay mono if all tracks are mono, panned to the centre and at the nearest depth. Bypass all track and master inserts.

If you close a sound with tracks, **Save Project…** keeps them. **Close Without Project** goes to the usual audio save review if needed. **Cancel** goes back to editing.

### Keep the original audio file

When saving changes requires lossy encoding or a change of format, check the summary before choosing **Save**. **Save a Separate Copy…** writes the audio under a new name. Pick an unused name. The open document still has its original name and unsaved edits. Save those edits separately or discard them when you close the document. For a mix, save a project as well if you want to reopen the tracks.

![The Opus save warning identifies a marker that the format cannot store and offers to save a separate copy.](images/save-copy.png)

An ordinary save at the same lossless settings needs no extra confirmation. When AUdit can change tags without re-encoding the original audio, it preserves the encoded samples.

### Recover unsaved work

macOS saves recovery copies as you work. A waveform recovery copy preserves full sample precision, named markers and ranges, tags and artwork, even for an MP3. It also retains the playhead, brackets and selected channels. You can keep editing during a save. Later changes go into the next copy.

When macOS reopens a recovered sound, **Command+S** saves to the original file with its encoder settings. An untitled sound prompts for a filename. If you edited MP3 samples, AUdit asks before re-encoding them. MP3 chapter times round to milliseconds. Use **File → Save As…** and choose WAV if you need sample-accurate markers.

If you added tracks before the interruption, the recovered document opens with those tracks. Choose **Save Mix** to update the original audio file or **Save Project As…** to preserve the tracks in a project.

### Save an editable project

Choose **File → Save** or press **Command+S**. To make another copy, choose **File → Save Project As…**. The project package contains the audio, clip positions, routing and effect settings. Unchanged recordings can retain their original sample width. Processed audio keeps the editor’s full precision.

When you rename a track or change the mix, AUdit reuses the unchanged media. On the same APFS volume, it can clone the media without writing its samples again. If it cannot clone the media, it checks and copies them into the new package. You can move the whole package to another Mac. When you use **Save Project As…**, choose a new name or an existing AUdit project. AUdit won’t replace an ordinary folder, even if it contains a file called `Project.json`.

If AUdit cannot find or read a project’s audio, choose [Locate Project Media…](#recover-a-project-with-missing-media-or-effects) to see the affected clips. Choose **Locate File…** for one source or **Locate Folder…** to search for several. Pick the original sound or the CAF from the project. AUdit imports it at the project rate. It checks the channels, length and clip ranges. Once you find each source, save to put the audio back into the package. An older project may have the clip ranges but lack the source channel count and full length.

### Preserve audio quality and metadata

AUdit remembers the format of the file you opened. If the audio, markers and file information still match the original, **Save** copies the original file. If you changed only tags or artwork, AUdit updates them and checks that the encoded audio still matches before replacing the file. Undoing all the way back to the original sound and file information, then saving, restores the original bytes even after an intervening save.

After a sample edit, AUdit uses the current sample rate and channels. It keeps the source codec and sample format where it can, including integer or floating-point PCM and AAC or Apple Lossless in M4A. A normal save keeps the tags, front cover art and markers that the format supports.

To save an earlier edit, see [Browse and restore edit history](#browse-and-restore-edit-history). Save one version to a new file if you need both.

Editing samples in a lossy format requires another encode. For MP3, AUdit reads the original bitrate mode, target or variable quality when available. For AAC, it uses the supported bitrate closest to the saved or measured bitrate. Vorbis can supply a nominal bitrate. For Opus and some MP3 files, AUdit uses the measured average.

FLAC files don’t record their compression level. After an edit, AUdit uses level 5 and retains the source bit depth. The level affects file size and encoding time. It has no effect on the decoded samples.

Use a lossless format if you expect to edit the file again. Each new MP3, AAC, Vorbis or Opus encode changes the signal. WAV, AIFF and FLAC preserve named markers at sample-frame positions. Large WAV files use RF64. Markers retain their positions beyond frame 4,294,967,295.

### Export chaptered audio

1. Add a marker at each chapter start, including the first frame if the opening should have a title. Give each marker its chapter name. To use named passages for a continuous programme, place markers at their starts.
2. Choose **File → Export Audio…** and expand **Advanced Options**. Check **MP3**, **AAC** or **ALAC**, select the format’s name and leave **Include markers** on. This option works independently of **Include text tags**. Clear **Include markers** to export without chapters.
3. To rearrange a single sound or interval, check the format, highlight its name and choose **Review Chapters…**. This opens a separate sequence without changing your document. Select a chapter to change its **Title**, **Gap after (frames)** or order. **Play Next Join** auditions both sides. Check the timing notes and choose **Save Chaptered File…** to write this version. **Close** returns to the original export options.
4. Reopen the file. Check chapter positions and names in the marker list. Delivery verification reads the output chapters. For distribution, check the file in the intended player as well.

AUdit supports up to 255 chapters per file. MP3 uses ID3 CHAP frames and an ordered table of contents. Times round to milliseconds. Move markers apart if they coincide after rounding. M4A uses Nero `chpl` chapters with times in units of 100 nanoseconds. Each M4A chapter title can use up to 255 UTF-8 bytes. Some players expect a different chapter format.

![A chapter sequence with editable titles, playback order and a gap in frames.](images/sequence-chapters.png)

![AAC encoder controls with Include markers enabled for chapter output.](images/aac-chapters.png)

### Edit a FLAC disc image

The marker editor shows native track indexes or indexes from a single-file text cue sheet. Move an index or trim the sound, then save to update the disc layout. New named markers are document markers. The original cue sheet identifies the disc tracks. AUdit preserves native catalogue numbers, ISRCs and track flags. CD tracks must start on 588-frame sectors at 44.1 kHz. Text cue times use 75 sectors per second.

Changes to tags or cover artwork keep the original embedded sheets, including text sheets for more than one file. AUdit asks before it writes over a file with a different sheet. It also asks if the disc layout cannot store your edit. The output format sets which tags and channel layouts the file can keep. AUdit prepares the audio before it replaces a file. It reports formats it cannot encode and files it fails to write.

To save several versions at once, choose **File → Export Audio…** and expand **Advanced Options**. Check the formats you need. See [Export one or more formats](#export-one-or-more-formats).

![WAV and FLAC are checked. MP3 is highlighted for editing but will not be written.](images/export-formats.png)

## Share and work from Finder

To see where an open sound or project is saved, choose **File → Show Document in Finder**. From Finder, use **Open With → AUdit** on a sound file or double-click a project.

For a finished export, choose **Share…** beside the file in **Export Audio…** results. Pick a service from the macOS share picker.

### Share a selection or a mix before saving

1. Mark the audio. Choose **File → Share → Share Selection…**. A project selection uses the marked range and chosen tracks. To share the whole project mix, choose **Share Project Mix…**.
2. Choose the format and settings, then choose **Prepare**.

   ![The Share sheet for audio, with Output encoding, Encoder Settings and Prepare.](images/share.png)

3. Check the file under **Ready to share** and choose **Share…**. If you change the encoder settings, prepare the file again.

### Exchange timelines with other editors

Choose **File → Export Timeline…** in a project. Choose **Final Cut Pro XML**, **AAF** or **OpenTimelineIO** and check **Transfer details**. Keep your AUdit project if you’ll need the original takes, track folders, processing settings or edit history.

![Export Timeline with Final Cut Pro XML, editable clips and two seconds of handles selected.](images/export-timeline.png)

Choose what the other editor needs under **Audio**. **Output rate** starts at the project rate unless you’ve set a fixed rate in Files. Changing it converts the exported audio and timing together. **Transfer details** shows the audio files in order, their lengths and the frames before and after each clip, all at the output rate. Check which tracks, effects and automation will travel with them.

- **Editable clips** keeps clip positions and trim points. **Handles (seconds)** includes that much extra audio on each side, where available. Set it to zero to send just the used audio, or select **Include complete sources** to allow trimming anywhere in the original recordings. Overlapping clips use separate lanes. If you enter an invalid length, choose **Restore Last Value** or correct the field. The field only affects trimmed clips. **Include source metadata** adds source tags and markers. It and **Include complete sources** start off each time. Timeline names, project markers and media timing may still identify a recording.
- **Rendered tracks** makes one WAV file per track with audio or retained time, including muted tracks and tracks excluded by a solo. Use it when the other editor lacks your plug-ins. It leaves out master effects.
- **Rendered mix** includes the audible tracks and the master processing in a single file.

If the review flags audio outside the mix, check the recording and clip names. **Trim to Clips** removes the handles and turns off complete sources. It still sends clips on muted tracks. **Use Mix** switches to the audible result.

Choose **Export…**, select a destination and choose **Export Here**. **Show in Finder** reveals the timeline. Send the whole folder, including **Media**. AUdit adjusts Broadcast WAV time references for trimmed sources. The exported audio includes the sound of a clip’s rack.

Final Cut Pro XML uses audio roles for track names. AAF uses linked 24-bit WAV audio. Render to keep clip gain in an AAF. OpenTimelineIO stores individual fades and gain in AUdit metadata, which other editors may ignore. Check the joins and levels after importing.

Choose **File → Import → Import Timeline…**, then **Choose Timeline…**. Open an **.fcpxml**, **.aaf** or **.otio** file and set **Project rate**. Read the warnings under **Timeline details**. AUdit converts recordings at other rates to the project rate. If you change the rate, check the new list before choosing files.

1. Select a source in **Required media**. Each entry lists the clips that use it. Compare the required frames, channel count and listed length with the recordings on the right.
2. If audio has moved, click **Locate Folder…**. AUdit checks that folder and its subfolders for matching names. Choose **Locate File…** to check a recording with a different name.
3. If two files have the same name or the length differs, check the paths and choose **Use file**. A recording that ends before the last trim or lacks a required channel cannot be used. After replacing a file, click **Check Media**. Unchanged choices stay in place.
4. When the unresolved count reaches zero, click **Open Project**. AUdit opens an unsaved project and leaves the original files in place.

![Import Timeline with two recordings named audit-demo.wav awaiting a choice.](images/import-timeline.png)

Use linked audio for AAF. For nested edits, video effects or transitions, ask for an audio-only timeline or rendered tracks. Play the result and check the first and last sync points before saving.

### Share an editable project

Choose **File → Share → Share Project Archive…**. Before clicking **Prepare**, check **Archive contents** and **Transfer details**. You can see which tracks are muted, which recordings belong to earlier edits and which include a rack original.

For a copy with no original recordings, turn on **Create a redacted project**. AUdit renders the audible mix to one track in **Mix.auditproject**. The copy omits the original names, markers, settings, edit history, plug-ins and analysis. Listen to the mix first. Redaction can’t remove speech that’s audible in it. Leave this option off to share the original tracks and choose what goes with them.

- **Include edit list and saved versions** is on by default. Clear it to omit decisions, previous arrangements and recordings referenced only by those versions.

- **Include saved analysis and transcript** is off by default. To make it available, [store the analysis in the project](#save-an-analysis-with-a-project-or-in-a-separate-file).

- **Include project settings** starts off. Select it to send any preferences saved with this project. Folder permissions stay on your Mac.

- **Include listening preview** is off by default. The preview contains the first eight seconds of the mix, or the whole mix if it’s shorter.

![Project sharing with the edit list included, analysis and preview off, and a count of source recordings.](images/project-sharing.png)

AUdit makes a ZIP with the project and its source audio. Whole recordings can contain speech outside the clips you hear. Names, review titles and markers may include private text. Share an exported mix if the recipient should hear only the result. On the other Mac, open the ZIP and then open the `.auditproject` inside it.

### Start a batch from Finder

Create a shortcut in the macOS Shortcuts app.

1. Set the shortcut to receive **Files** from Finder and turn on **Use as Quick Action**.
2. Add **Process Audio Files in AUdit** and pass **Shortcut Input** to **Audio Files**. If needed, turn on the shortcut in the Finder extensions in System Settings.
3. Select one or more recordings in Finder and run the shortcut from **Quick Actions**. AUdit opens **Batch Processing…** with those recordings. Check the input list, recipe and output folder before starting the batch.

### Preview a project in Finder

Select the `.auditproject` file and press **Space** for Quick Look. Check the saved duration, sample rate, track and clip counts and any missing media. With VoiceOver, interact with the track list for details. Finder can also display the timeline in the thumbnail.

For sound in Quick Look, turn on **Settings → Files → Include listening preview in saved projects** and save the project. The package keeps up to the first eight seconds of the saved mix. Use **Play Listening Preview** and **Stop Listening Preview**. To take the sound out of the package, turn off the setting and save again.

## Set encoder defaults for new files and exports

1. Open **Settings → Files**. Choose a **File type**.
2. Set the options for that type. For example, choose **MP3**, **Constant bitrate** and **128 kbps**. New MP3 exports start at that rate. Choose **WAV** and **24-bit PCM** to set a WAV default.

   ![Files settings with the default export folder and name pattern.](images/settings-files.png)

3. To restore a single field, choose it under **Reset One Option**. Use **Reset This Format…** for all changed encoder options of the selected file type. Check the changes and click **Reset**. The defaults apply to new files and later exports. An open file keeps its own save settings.

- **WAV and AIFF** support integer PCM at 8, 16, 24 or 32 bits, or 32- or 64-bit floating point.
- **FLAC** has an integer bit depth and a compression level from 0 to 8.
- **Apple Lossless** has integer depths of 16, 20, 24 and 32 bits.
- **MP3** takes a variable quality of 0 (highest) to 9, or a target for constant or average bitrate.
- **AAC** has a target bitrate and a quality setting.
- **Ogg Vorbis** takes a quality from −1 to 10 or a nominal bitrate.
- **Opus** takes a target bitrate and decodes at 48 kHz. With surround audio, Opus uses the source speaker positions. With independent inputs, AUdit keeps the channel order when you open and save the file. For players that need speaker channels, export a stereo copy.

For labelled multichannel audio, FLAC, Opus and Vorbis exports put speakers in the order the format requires. If a selection omits a required speaker, choose a stereo mix or export one channel at a time. For independent microphones, Opus can store discrete streams.

Where the format allows it, choose **Match sound**, a supported rate or a mono or stereo layout. Turn on **Dither when reducing integer precision** to add triangular dither when reducing the bit depth. Set **Include text tags** and **Include cover artwork** for what you want to keep. WAV, AIFF, FLAC, MP3, AAC and Apple Lossless also have **Include markers**.

For a waveform with two or more inputs, choose **Stereo** for a left and right output. AUdit uses the speaker labels, sends centre dialogue to both sides and drops the low-frequency effects channel. Without labels it places the inputs on alternate sides. When more than one input goes to a side, AUdit scales their sum to leave room.

For separate microphones, turn on **Assign input channels manually**. Set each input to **Left**, **Right**, **Both** or **Off**. Click **Audition Stereo Routing** for two inputs or **Audition Stereo Downmix** for more than two. You’ll hear up to eight seconds. The routing applies to the highlighted format. Saving a project preserves the layouts of its source files.

In the Save panel for a new file, **MPEG-4 Audio** can be AAC or Apple Lossless. To choose the codec, set **Settings → Files → New M4A documents**. An open M4A file keeps its own codec on save.

## Export one or more formats

### Export a single file

1. Choose **File → Export Audio…** or press **Command+Shift+E**. The sheet opens on the current sound or project. Exporting a copy leaves the document’s name and saved state unchanged.
2. Enter a **File name**. AUdit adds the extension. Use **Choose…** beside **Location** to change the folder. If that file exists, AUdit shows the numbered name it will use.
3. Choose **Format** and set the sample format, compression level, bitrate or quality. The available controls depend on the encoder. You can also press **Command+Shift+P** and search for “Export as MP3” or another format to open the sheet with that encoder selected.
4. In **Range**, choose **Entire sound** or **Entire project**. To export a marked passage, choose **Selection**. A waveform selection includes just the selected channels.
5. Choose **Export** or press Return. Choose the finished path to show the file in Finder. **Close** returns to your document.

![Export Audio set to write audit-demo.wav, with Location, Format, Sample format and Range.](images/export-single.png)

### Export several files or change the encoder settings

1. Expand **Advanced Options**. For a project, choose **Project mix**, **Separate selected tracks** or **Mix selected tracks** under **Tracks**. A mix follows mute and solo and uses master processing. Separate tracks use their own gain and effects. AUdit includes muted tracks you select for separate export and skips empty tracks. Collapsing **Advanced Options** keeps the chosen formats, ranges and tracks.

   ![Export Audio planner with WAV and FLAC selected and Verify Exported Files enabled.](images/export.png)

2. Choose the **Range**.

   - **Entire sound** or **Entire project** uses the whole sound or mix. For separate tracks, choose **End all files at the project end frame** to make files of the same length. AUdit fills the ends with silence or cuts effect tails at that frame.
   - **Selection** uses the marked frames and, in a waveform, the selected channels.
   - **Between markers** gives you **Starting marker** and **Ending marker**, or **Export each consecutive marker interval**. The start and end of the sound are in the list. Project cue times follow the audio to its current place in the timeline.
   - **Named ranges** lists saved ranges with boxes. Use **Select All Ranges** to check all of them. Use **Clear Range Selection** to start with none, then check the ones you want.

   Set brackets, markers or named ranges in the editor before you open Export.
3. Check the formats to write under **Output formats**. Click a format name to edit its encoder. For instance, with WAV and FLAC checked you can still highlight MP3. The heading says **Editing MP3 · not included**. The total counts files across all checked formats.
4. Choose a **Location** and type a **Name template**. The initial choices come from **Default output folder** and **Default file and folder pattern** in Files. A slash makes a folder. To include a brace in a name, type it twice. AUdit adds the file extension.
5. Choose **Review Outputs**. Use the arrow keys to select a file. Read its path, source frames, conversion, tags, naming action and verification target below the list. The end frame is the first frame left out. Type a name, format, rate or status in **Search outputs** to narrow the list. Searching leaves the export choices intact.
6. Choose **Read Export Summary** to hear the source, range, formats, path and counts. Use the edit buttons under a file to correct a problem, or choose **Edit Options** to return to the planner. Choose **Export** when the paths and options are right.

![Output review lists the named marker intervals and encoder details for the selected file.](images/export-review.png)

If some project media are missing, you can still export tracks that have all the audio they need. When you export a range, AUdit can skip missing clips outside that range, even on the same track. Depth processing may need earlier audio for reflections. Plug-ins may need material beyond the range for look-ahead or tails. If you need to locate a source, the export window identifies its track.

For example, use `{format}/{track_name}` and check WAV and MP3. For a track called “Voice”, this gives `WAV/Voice.wav` and `MP3/Voice.mp3`. AAC and Apple Lossless both have the suffix `.m4a`. This pattern puts them in AAC and ALAC folders.

### Build file and folder names

- **`{format}`** uses the format, such as `WAV`, `MP3`, `AAC` or `ALAC`.
- **`{project_name}`** uses the project or sound name without the file extension.
- **`{track_name}`** uses the track name for a track export. For a whole sound or mix, it uses the document name. A marked waveform adds “Selection”. A mix of selected tracks adds “Selected Mix”.
- **`{track_number}`** uses the track’s place in project order, starting at 1. A single mix or waveform uses 1.
- **`{marker_name}` and `{marker_number}`** use the first marker’s name and its place in the list of intervals, starting at 1. Outside a marker range they use `Whole` and `1`.
- **`{range_name}` and `{range_number}`** use the named range and its place in time order, starting at 1. Outside a named range they use `Whole` and `1`.

**Conflicting names** applies to existing files and repeated names within the job.

- **Number** adds a suffix such as “ (2)”. This is the default.
- **Skip** leaves an existing file alone. For repeated names, AUdit writes only the first available file.
- **Stop** blocks export until you resolve the conflict.
- **Replace after confirmation** lists the existing files to replace. Check their names and folder, then choose **Replace Files** or **Cancel**. Repeated names in the same job and symbolic links still block export. If a file changes, review it again.

Choose **Refresh** to check the folder again. If a saved folder is unavailable, choose another. AUdit rechecks the destination before moving files into place.

AUdit checks the staged files before it puts them in place. If that step fails or you cancel, AUdit removes files this job wrote. The results list skipped files. Choose a finished path to show it in Finder.

To specify an exact path for one output, expand **Advanced Options** or choose **Review Outputs**, then choose **Export One File As…**. The Save panel asks for confirmation before replacing an existing file. If another app changes the file or saves a new one with that name during export, AUdit stops. Check the file in Finder before trying again or choose a different name.

To save just the marked passage and selected channels of a waveform, choose **File → Save Selection As…**. Open **Encoder Settings…** to change the options for that file.

### Save an export setup

1. In **Advanced Options**, choose the formats, range, conversion, folder pattern, naming rule and metadata options. Select **Export Setups…**.
2. Enter a **Setup name**. **Verify files** defaults to **When a delivery target is set**. With that choice, a requirement on any checked format turns on verification for the job. Choose **Always** to check even without targets or **Never** to leave verification off. If you changed **Verify Exported Files**, the setup starts with that choice.
3. Choose **Save Setup**. To update a setup, enter its existing name and choose **Confirm Change**. Choose **Cancel Change** to keep the saved version.
4. In another sound or project, expand **Advanced Options**, open **Export Setups…**, select the name under **Export setups** and choose **Use Setup**. Check the new paths and ranges in **Review Outputs**. You can also search for a setup by name in **Run Command…**. **Back to Options** returns without loading the setup.

![A saved setup with WAV and FLAC selected, the folder pattern and the verification rule.](images/export-setups.png)

AUdit uses the current project’s delivery specifications, selected tracks, brackets and local output folder. A setup recalls the positions of markers and named ranges in their lists. For instance, the second boundary refers to the second boundary in the new sound. If a boundary or track choice is missing, select the right source before using the setup. Manual routing needs the same number of input channels. Check the mapping when the input order changes.

To remove a saved setup, select it and choose **Delete Setup…**, then **Confirm Change**.

### Decide which metadata to carry over

**Advanced Options → Metadata Rules…** applies to all checked formats. **Use encoder settings** leaves each format’s choices in effect. Choose **Preserve**, **Omit** or **Ask** for **Text tags**, **Cover artwork**, **Markers**, **Private tags** and **Unsupported fields**. With **Ask**, choose an answer in **This export**. AUdit saves the question with the setup and clears the answer after export.

Private tags are original container fields outside the editable text and artwork. Some cannot move to another file type. The review warns about these fields and about markers in Vorbis or Opus. To stop when a destination cannot carry the metadata, choose **Preserve** for **Unsupported fields**. Select a compatible format or allow AUdit to omit the unsupported information.

![Metadata Rules asks about markers for this export and omits private tags.](images/export-metadata.png)

### Listen to an encoded preview

For AAC or MP3, choose **Play Original** or **Play Encoded** under encoder settings. Both use the current channels and rate and play up to the first eight seconds. **Play Encoded** encodes and then decodes that span. Switch while the sound plays to compare at the same point. For a job with more than one source or range, choose a **Preview source** first. Use **Stop Preview** to stop. You can also compare from **Encoder Settings…** when you save a waveform selection.

### Choose an encoder for a delivery

To set future defaults, open **Settings → Files** and choose a **File type**. To set one export, open **File → Export Audio…**, expand **Advanced Options** and select the format’s name. For a single file, such as **Save Selection As…**, choose **Output encoding** and **Encoder Settings…**. Make the change and choose **Done**. A change to the encoding loads the saved defaults for that format.

- **Sample rate** sets frames per second. It starts at **Match sound**. WAV, AIFF, FLAC, Apple Lossless and Vorbis offer 8, 11.025, 12, 16, 22.05, 24, 32, 44.1, 48, 88.2, 96, 176.4 and 192 kHz. MP3 uses those rates up to 48 kHz. AAC uses them up to 96 kHz and adds 64 kHz. Opus shows **Decoded sample rate** as 48,000 Hz. For a 96 kHz sound going to an MP3 player, choose 44,100 or 48,000 Hz in the MP3 options.
- **Channels** starts at **Match sound**. **Mono** mixes to one channel. **Stereo** makes a left and right pair. With two or more waveform inputs, Stereo shows the routing choices. Use **Audition Stereo Routing** for two inputs and **Audition Stereo Downmix** for more than two. Use **Stop Downmix Audition** to stop. A change to an option or range stops the preview. Check the channel choices again if you switch between the whole sound and a range that uses other channels.
- Choose a specific rate to see **Resampling quality**. **Maximum** is the default. **High**, **Medium** and **Low** use less processing. AUdit skips rate conversion if the rates match.

- **Sample format** defaults to **Match source** for WAV, AIFF, FLAC and Apple Lossless. AUdit chooses a compatible depth. New audio without a source depth defaults to 24-bit integer. WAV and AIFF also support floating-point PCM. FLAC offers 8-, 16-, 20-, 24- and 32-bit integer PCM. Apple Lossless offers 16, 20, 24 and 32 bits. For a floating-point copy to edit in another app, choose WAV and **32-bit float**.
- **Dither when reducing integer precision** starts off and shows for sample formats that support it. Use it when you lower integer bit depth, such as 24-bit to 16-bit PCM. It adds low-level triangular noise when it rounds the samples. Float outputs have no dither switch. AUdit skips dither for exact copies at the same precision, including a change of channel order.
- FLAC **Compression level** starts at 5. Use 0 for the fastest encode, or up to 8 for more compression. The decoded samples are the same at each level for the same sample format.
- **MP3 mode** starts at **Variable quality**, with **Variable quality** at 2. Lower values give higher quality from 0 to 9. **Constant bitrate** aims for a fixed rate. **Average bitrate** lets the rate vary around its target. Both show **Target bitrate**. For a service that needs a fixed rate, you can choose a constant 128 kbps.
- **Target bitrate** starts at **Automatic**, or **Use quality setting** for Vorbis. MP3 offers 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 192, 224, 256 and 320 kbps. AAC, Vorbis and Opus also list 384, 448 and 512. The encoder uses the target as a request. The result depends on the codec, channels and sample rate.
- AAC **Encoder quality** sets how much work the encoder does while it aims for the target bitrate. Choose **Minimum**, **Low**, **Medium**, **High** (the default) or **Maximum**. For Vorbis, set **Target bitrate** to **Use quality setting** to show **Vorbis quality**. It starts at 5.5 and goes from −1 to 10 in half steps. Higher values favour quality. Choose a target bitrate if the delivery calls for a nominal rate.
- For WAV, turn on **Include text tags** to see **Broadcast WAV clock**. **Follow the source** is the default. A selection or split starts at the timestamp of its first retained sample. AUdit converts that timestamp to the output sample rate and updates standard numeric iXML clock fields. To give a new assembly its own timestamp, choose **Set a new origin** and enter **Start frame at output rate** in samples since midnight (default 0). **Remove bext and iXML** removes both chunks and all their fields.
- **Include text tags**, **Include cover artwork** and, where supported, **Include markers** are on by default. Clear the checkboxes for any information you want to omit. In Settings, use **Reset One Option** to restore the default value of a single field for the selected codec.

### Review a delivery and resolve an unavailable Export button

Export starts with **WAV**, **Entire sound** or **Entire project** and **Conflicting names → Number**. With the app’s default folder setting, a saved sound starts in its own folder. For an untitled sound, choose a folder. To reuse a folder, open **Settings → Files** and click **Choose…** by **Default output folder**. **Reset** takes you back to the app default. The factory **Default file and folder pattern** is `{format}/{track_name}`. For one file, AUdit omits the format folder. A custom folder pattern still applies.

To make a file for each chapter, place a named marker at each chapter start. Open **Export Audio…**, expand **Advanced Options**, choose **Between markers** and turn on **Export each consecutive marker interval**. In **Name template**, enter `{project_name}/{marker_number} - {marker_name}`. Check a format and review the list. If the first marker comes after the start, the sound before it makes its own file. Add `{format}/` at the start of the template for a folder per codec.

To make stems that line up, select the tracks in project order. Choose **File → Export Selected Tracks…**, set **Entire project** and tick **End all files at the project end frame**. Use `{project_name}/{track_number} - {track_name}`. Choose a lossless format and check the output paths. The number is the track’s place in the project. For a combined submix with master processing, choose **Mix selected tracks**.

In **Review Outputs**, use the status to find what needs a change.

- **Ready** means AUdit can write the file. **Numbered** adds a suffix such as “ (2)”. **Skipped** leaves a file alone. **Conflict** blocks the export. Use **Edit Options** to change the naming rule or template. Use a path within your output folder. Use one slash between names. Leave off the first and last slash and the file extension.
- **Encoder settings need attention** means the chosen options cannot encode this source. Choose **Edit Options** and highlight the format. Change the field named in the review. For example, choose **Stereo** or **Mono** for a multichannel MP3, or choose a rate that MP3 supports. FLAC, Vorbis and Opus take up to eight channels. If AUdit needs an offline recording, locate it in the project and try again.
- If a folder or filename changed outside AUdit, choose **Refresh**. If the folder is unavailable, choose **Choose Folder…**. The job needs at least one file it can write and no errors that block export.
- **Read Export Summary** speaks the review with VoiceOver on or off. **Cancel** stops a job. When it finishes, activate an output path to show it in Finder or choose **Share…** beside a finished file. **Close** closes the planner.

### Verify exported files

In **Export Audio…**, expand **Advanced Options**, highlight a checked format and choose **Delivery Specification…**. Enter what you need to check. Leave a field blank to skip that check. AUdit tests the files it writes. Set the encoder options and adjust levels before you export.

- **Required sample rate (Hz)** and **Required channel count** check the decoded rate and number of channels. For stereo at 48 kHz, enter 48000 and 2. The channel count alone doesn’t specify the speaker order.
- **Target integrated loudness (LUFS)** takes −70 to 0. Once you enter a target, **Loudness tolerance (LU)** takes 0 to 20. Leave it blank to allow up to 1 LU on either side of the target.
- **Maximum true peak (dBTP)** takes −70 to +12. To keep the decoded true peak at or below −1 dBTP, enter −1.

Choose **Save Specification** to save the values for that format and return to the planner. You can also edit them in **Files** in AUdit Settings or Project Settings. Save the project to keep its own requirements. **Reset Specification** clears the fields. To clear the saved values, choose **Save Specification** after a reset. **Back to Options** leaves the saved values as they were.

![WAV encoder settings with a custom Broadcast WAV origin specified in output frames.](images/broadcast-clock.png)

Turn on **Verify Exported Files** before exporting. It starts off until you turn it on or load a setup that requests verification. After export, **Verification Results** shows the measured format, channel count, length, integrated loudness and true peak. AUdit explains any missing readings. If you stop verification, the files and completed results remain available.

AUdit checks markers in WAV, AIFF and FLAC, and chapters in MP3, AAC and Apple Lossless. It also checks WAV broadcast and iXML timestamps. For labelled multichannel exports, AUdit compares the decoded speaker labels with the encoder input. If you see **Format and duration checked. Speaker positions unspecified.**, the file had no speaker positions to compare. Even matching labels can’t identify a signal recorded through the wrong input. Listen to the channels before delivery.

If a flag has a time, select the file and choose **Play Flagged Passage**. You hear that spot in the exported sound. Choose **Stop Flagged Passage** to stop. Choose **Go to Source Passage** to go to the same spot in the document. This needs the original source and its export mapping. Choose **Back to Options** to return to the planner. Choose **Verification Results** to read the report again.

### Retry failed outputs

After a multi-file export, **Review Outputs** shows the paths AUdit actually wrote and the verification result for each file. Choose **New Review** to check the destination afresh.

1. In **Verification Results**, select the file that failed. An edit button takes you to the relevant option. For example, **Edit Channels** opens the encoder for that file. Check the target before changing it. For an audio-level problem, use **Go to Source Passage** to correct the mix.
2. Following an edit button limits the next export to failed files. To do this directly, choose **Review Failed Only**. Check the new names, resolve conflicts and choose **Retry Failed**. With **Number**, the earlier files stay on disk.
3. To prepare a fresh export of all the checked formats, choose **All Outputs**.

## Settings reference

### Change settings for one project

Choose **File → Project Settings…** with the project open. Check the project name under the window title. If you switch to another document, this settings window still belongs to the named project. Searching, saving a template or restoring a layout here uses that project. Choose a pane or search for a setting just as you would in AUdit Settings. For example, turn on **Close gaps automatically** for an interview and leave it off for a music project.

Save the project to keep its settings. Changes to the defaults in AUdit Settings still apply to any setting you haven’t changed in this project. Undoing an audio edit leaves project settings alone. When you open a project from another version of AUdit, the app uses the settings it recognises. An unsupported choice or a value outside the allowed range leaves that control at its AUdit setting.

A pin beside a setting shows where its value comes from. An outline pin means the project follows AUdit Settings. Changing the value fills the pin. To keep the current value even if you change AUdit Settings later, click the outline pin.

Click a filled pin to use the application setting again. **Settings Actions → Undo Reset** restores the last value you removed. With VoiceOver, move from the setting to its pin. The button names the action, **Keep This Value in Project** or **Use Application Setting**, followed by the setting name. Press **VO+Space** to make that change. If there’s no value to keep yet, the button is dimmed.

![Project Settings with pins beside the controls. A filled pin marks a value saved in the project.](images/project-overrides.png)

To compare all values, including settings hidden by another choice, choose **Settings Actions → Compare Settings…** in the toolbar. Search by name or set **Show** to **Overrides**, **Inherited**, **This Mac** or **Unavailable Settings**. Select a row to compare the project’s current value with AUdit Settings and the factory default. **Show Setting** takes you to the control. **Unavailable Settings** lists items such as missing folders or presets.

- Choose **Keep This Value in Project** to keep the current choice even if the AUdit setting changes. For example, you can keep the MP3 bitrate and let the encoder mode follow AUdit Settings.
- Choose **Use Application Setting** to remove the selected override. The value will follow AUdit Settings again.
- A setting marked **This Mac** applies to every document on this Mac. **Show Setting** takes you to AUdit Settings for these controls.

![Compare Project Settings shows the current value and its source in each row. The AUdit setting and factory default appear below.](images/settings-review.png)

#### Copy settings between projects

1. Open **Project Settings…** for the project that will receive the changes. Choose **Transfer Settings…**, then **Copy From Open Project** and the source project. For a saved settings file, choose **Import File…** instead.
2. Tick the sections to copy. When copying from another project, leave **Include inherited values** off to copy only its overrides. Turn it on to keep the source’s current choices even if the application defaults change.
3. **Merge** keeps the other overrides in the receiving project. **Replace in selected sections** removes other transferable overrides in those sections. Both choices use the incoming value where two overrides conflict. Check the changes on the right. If a required preset or analysis recipe is missing, choose another in the source and copy again. When a name is already in use for different settings, AUdit adds a number to the incoming preset or recipe and selects it. The existing one stays available.
4. Choose **Apply**, then save the project. **Cancel** leaves it unchanged.

To create a file, open the source project’s **Transfer Settings…** window. Choose **Export This Project**, tick the sections, review the list and choose **Export…**. Give the file a name ending in .auditsettings. It contains the values in the list, including any selected effect presets and analysis recipe. **Files** includes named export setups. Unselected effect presets and recipes, keyboard shortcuts, hardware assignments, folder permissions, warning choices and recent activity stay out of the file.

![Transfer Project Settings showing the sections and settings selected for export.](images/settings-transfer.png)

Keyboard shortcuts apply across AUdit. The rows marked **All documents** or **on this Mac** open **AUdit Settings…**. These include launch behaviour, automatic window tiling, new document defaults, the recording menu bar item, plug-in scanning, waveform sessions and archived take retention. Changing them there affects other documents too. AUdit ignores older project values for these settings.

Folder permissions stay on the Mac where you granted them. When a project arrives from another Mac, open **Project Settings… → Files → Storage**. Choose **Locate on This Mac…** for each missing folder. AUdit remembers that choice here without changing the folder on the other Mac. Click the filled pin beside a folder to use the application setting again. The output folder in **Files** works the same way.

![Project Settings showing missing scratch and recording folders, the temporary fallback and the controls for locating each folder.](images/project-folders.png)

If the scratch folder is unavailable, AUdit uses the system temporary folder. For a missing recording folder, choose a folder and click **Use Once** to record one take there. The take stays in its **Recorded Takes** subfolder. For a missing export folder, choose a destination in the export window. Neither choice replaces the saved project setting.

![Project Settings with Editing selected in the sidebar and the project controls in the toolbar.](images/project-settings.png)

### Change AUdit settings

In both settings windows, click a group name to show or hide its controls. With the name focused, press Space to toggle it, Right Arrow to open it or Left Arrow to close it. VoiceOver reads the name and whether the group is expanded. Groups stay as you left them while the window is open.

**Changed** means a setting in the group differs from its factory value. **Project override** means the project keeps a value of its own. Opening a group leaves its values alone.

![Project Settings with a Project override beside the collapsed New tracks and clips group.](images/settings-project-override.png)

Choose **AUdit → Settings…** or press **Command+Comma**. Select a category in the sidebar. Use Up Arrow and Down Arrow to move between categories. Each pane keeps its scroll position until you close the window. When you return to **Recording** or **Audio**, the window also remembers the **Recording type** for input warnings and the **Signal** for meters. With VoiceOver, interact with **Settings categories** and select the row you want.

Four categories have a second section. In **General**, choose **New Documents** for sound formats, project templates and new tracks. In **Editing**, choose **Analysis**. In **Files**, choose **Storage**. In **Effects**, choose **Generators**. The section selector is above the settings.

Use **Analysis → Analysis Settings…**, **Effects → Effect Settings…** or **Tools → Generate → Generator Settings…** to go straight to the relevant section. With a project active, these commands open its settings. **Keyboard Shortcuts** applies to all documents and appears only in AUdit Settings.

![General settings showing the launch choice and initial keyboard focus.](images/settings-general.png)

Type in **Search settings** in the toolbar. Exact names come first in the sidebar. Press Return to open the first match, or use Down Arrow and Up Arrow to browse the results before pressing Return. You can keep typing as you browse. VoiceOver reads the setting, its location, its value and its place in the list. Clear the search to see the categories again.

AUdit opens the group and focuses the setting or the control you need to change first. For example, if **Split take files** isn’t set to **By duration**, a search for **Seconds per part** takes you to **Split take files**. **Back to Results** returns to the search field and keeps your search. **Help** opens the relevant part of the manual.

![A search for scratch in the toolbar selects Scratch folder under Working storage. Back to Results and Help appear below the list.](images/settings-search.png)

To see what you’ve changed, use **Show changed settings** in the toolbar. In Project Settings, **Show project overrides** lists the choices saved with that project. Press the same button again to remove the filter.

Choose **Settings Actions → Compare Settings…** to check a factory default. Select a setting to see its location, current value and default. If another choice hides the setting, the window tells you what to change first. Choose **Show Setting** to go there.

![A search for the channel number used to find pauses leads to the channel rule in Analysis. Choose One channel to enter a number.](images/settings-prerequisite.png)

Open **Settings Actions** in the toolbar. Choose **Reset Setting** and the name of one setting, or choose **Reset Section…** for all changes in the current section, including those outside the search results. Check the old and new values, then choose **Reset** or **Cancel**. In Project Settings, a reset makes those settings follow AUdit again.

Some settings appear in two places. For example, resetting **Recording** includes the recording folder and history options you also see in **Files → Storage**. A change in either place applies to both.

Choose **Settings Actions → Undo Reset** to undo the last reset in this window. A section reset keeps saved items, including templates, recipes, export setups, equipment roles and custom shortcut layouts. Reset warnings separately in **General**.

![The reset confirmation shows each setting’s current value and the value that will replace it.](images/settings-reset.png)

In direct downloads that support [automatic update checks](#check-for-updates), you’ll find those options in the **AUdit** menu.

![Editing settings with selection edges and groups for preview, snapping, pointer controls and fades.](images/settings-editing.png)

### General

- **When opening AUdit without a document** applies to this Mac. **Ask each time** (the default) shows the [New Document window](#open-a-sound-or-a-project). **New sound** and **New project** go straight to the chosen editor. **Open a file** shows the file picker. **No document** leaves the menus available without opening a window. Opening a file or restoring a document skips this setting.
- **Initial keyboard focus** defaults to **Editor**, which puts focus on the waveform or a track lane. Choose **First available control** to follow the window’s tab order. In an empty project, both choices start on **Import Audio…**.
- **Warn before saving a layered sound as a mix** is on by default. Before you save a mix over the original audio file, AUdit asks which version to keep. Choose **Save Project As…** to keep the tracks separate.
- **Warn about VoiceOver shortcut conflicts** is on by default. AUdit asks for confirmation when you assign a Control+Option shortcut that VoiceOver might use. This setting applies across projects on this Mac.
- When a warning is off, choose **Restore Save Mix Warning** or **Restore Shortcut Warning** to turn just that warning on. **Reset Warnings** in AUdit Settings restores both warnings. In Project Settings it removes the project’s save warning choice and uses the application setting. **Reset Warnings** is dimmed if there’s nothing to reset. When you restore warnings, keyboard focus returns to a warning switch. You can reverse **Reset Warnings** with **Settings Actions → Undo Reset**.

![General settings with both warnings off and a separate Restore button for each.](images/settings-warnings.png)

- **Document recovery interval (seconds)** sets the delay before AUdit writes a recovery copy. The default is 60 seconds. Choose a value from 5 to 3,600. You can set a different interval in each project. Save the sound or project to keep a permanent copy.
- **Keep archived take backups** defaults to **Indefinitely**. Choose 7, 30, 90 or 365 days for automatic removal. AUdit verifies the archive copy before moving the old take to the Trash.

#### New Documents

**Sound sample rate** and **Channels** set the format for new waveforms. The defaults are 44,100 Hz and mono. New sounds can have 1 to 32 channels. The sample rates are 8, 16, 22.05, 24, 32, 44.1, 48, 88.2, 96, 176.4, 192 and 384 kHz.

**Starting template** defaults to **Empty project**. With this choice, set **Project sample rate** (48 kHz by default). Select a named template to see its sample rate and track count.

Enter a **Template name** and choose **Save Current Project as Template**. In **Template Options…**, **Keep input assignments** starts on. **Keep monitoring choices**, **Keep track colours** and all settings sections start off. See [Start with a sound or project template](#start-with-a-sound-or-project-template). **Remove Selected Template** leaves projects created from it intact.

##### New tracks and clips

- **New track channels** sets **Tracks → Add Track** to Mono by default or Stereo. Choosing **Mono Track** or **Stereo Track** directly takes precedence. Imports use the source format.
- **Track name prefix** defaults to “Track” followed by the track number. **Number imported tracks instead of using filenames** starts off.
- **Link moves on new tracks** starts off. When on, tracks imported together form a group. A new empty track joins the selected track’s group if it has one.
- **When moving new clips** defaults to **Mix overlapping clips**. **Prevent new overlaps** blocks a move that would create or increase an overlap. **Move later clips** shifts later clips with the one you move. New recordings, imports and waveform pastes use the fade lengths and curves from **Editing**. Zero leaves an edge unfaded. Pasting timeline clips preserves their fades.
- **Automation between points** sets the starting ramp for new tracks. Choose **Linear** (the default), **Smooth** or **Hold**. Changing a default leaves existing clips and automation as they are.

##### Clips & Markers

- **Starting browser filter** defaults to **Clips and markers**. Choose **Clips** or **Markers** to show just one type when you open the browser. Use **Show** to change the current list.
- **Browser sort order** offers **Start position** (the default), **Track order** and **Name**. **Browser time units** shows positions and lengths in **Minutes and seconds** by default. Choose **Sample frames** for precise comparisons.
- **Focus search when opening Clips & Markers** starts on. Turn it off to focus the results if there are any. **Show Clips & Markers VoiceOver rotors** starts on. It adds Clips and Markers rotors for the results in view.
- **Show Clips & Markers beside the timeline when there is room** starts on. In a small window, the browser fills the editor. Turn it off to fill the editor in wide windows as well.
- **Marker audition length (seconds)** starts at 3 and accepts 1 to 30 seconds. It sets how much you hear from a marker. At the end of the file, you hear that much of the sound before the marker. An audition of a clip plays the whole clip.

### Editing

- **Snap selection brackets to the nearest zero crossing** moves a waveform bracket to a crossing when you set it. It starts off so the mark stays at the playback frame. **Zero-crossing search radius (ms)** starts at 10 and accepts 0.1–100 ms. A small radius keeps the mark close to the frame you choose. **Reference channel** uses the first selected channel by default. You can choose a channel by number. The snap commands use both settings even when the switch is off.
- **Snap selection to nearby markers** is off. Its tolerance starts at eight screen points. **Snap clips to markers**, **Snap clips to other clip edges** and **Snap clips to the playhead and brackets** are on, each with a seven-point tolerance. **Snap to the time grid** is off, with a seven-point tolerance and a **Grid interval (ms)** of 100. Choose 1–40 points per target and 0.01–60,000 ms for the grid.
- **Snap priority** starts at **Standard**, which favours a waveform marker or the nearest project target. Choose **Nearest**, **Markers first**, **Clip edges first**, **Time grid first** or **Zero crossings first** to change that order. Watch the target name and frame while dragging. Hold Option to bypass snapping. Typed positions and one-frame changes stay exact.
- **Pinch to zoom about** offers **Pointer** (default), **Playhead** and **Selection centre**. Option-pinch uses the pointer. **Drag inside a selection** normally starts a new selection. Choose **Move the selection** to slide the brackets together or **Adjust the nearer bracket** to change one end. Option-drag starts a new selection.
- **Drag threshold** starts at **Standard** (three points in the waveform, two in a project). Choose 1–20 points. **Edge scrolling speed** starts at 100%. Choose **Off**, 25%, 50%, 100%, 200% or 400%. **Reverse horizontal scrolling** starts off. These three settings stay on this Mac.

![Pointer and snapping settings with one tolerance beside each type of target.](images/pointer-settings.png)

- **Fade in** and **Fade out** each start at zero seconds with **Linear amplitude**. Choose **Linear decibels** for a fade measured in dB. Zero uses the whole waveform selection and leaves new project clips unfaded. A named effect preset supplies its own values.
- **Crossfade Clipboard** starts at one second, **Blend at Bracket** at 0.01 seconds and **Crossfade at Cut** at 0.01 seconds. Each offers **Equal gain** or **Equal power**. The first two start at equal power and Crossfade at Cut starts at equal gain. **If the overlap is too short** defaults to **Use available audio**. Choose **Require a shorter value** to enter the new length yourself. A plain cut never adds a fade.
- Under **After editing**, set each rule separately for **Cut or Delete**, **Paste**, **Mix**, **Replace**, **Overwrite**, **Insert or generate** and **Effects and processing**. **Standard** keeps the usual result for the command. **Collapse at the join** puts both brackets at the edit. **Select changed audio** marks the result. **Keep previous range** keeps the old frame numbers up to the new end of the file.

![Fade defaults and separate selection rules for seven kinds of edit.](images/fade-settings.png)
- **Close gaps automatically** is on by default. Later audio on the affected tracks or channels moves back to close the gap. Turn this off to keep the later audio in place. Preview Cut follows this setting in both sounds and projects.
- **Select all tracks when opening a project** starts off. Turn it on to start with all tracks selected. This lets you edit a set of mic tracks as a group. Narrow the track selection to edit one speaker.
- **Set start with primary click and finish with secondary click** is off by default. Turn it on to mark the two ends of a selection with the mouse buttons. In this mode, Control-click opens the waveform action menu.
- Under **Selection edges**, set a step for **Fine nudge** and one for **Coarse nudge**. **Fine nudge units** starts at **Time interval**. **Fine nudge interval** offers **0.0001 seconds**, **0.01 seconds** (default), **0.1 seconds**, **1 second**, **10 seconds** and **1 minute**. Time steps round to whole frames and move at least one frame. Coarse nudge starts at 10% of the view. For either step, **Percent of view** changes the step with zoom. **Seconds** and **Milliseconds** let you pick a time step. **Sample frames** moves by the number of frames you set. AUdit keeps the amount you set in each unit.
- **Preview range units** starts at **Sample frames** in the preview range dialog. Choose **Seconds** to type a time. **Show preview range on waveform** starts on. It draws a dashed outline once you set the range.
- **Show unavailable commands** starts on. Turn it off to show just the commands you can use in **Run Command**. **Show command shortcuts** starts on and shows the active keys in the list.

#### Sample Editor

These settings apply the next time you [repair individual samples](#repair-individual-samples). They leave a repair in progress alone.

![Editing settings showing graph width, amplitude scale, context, jump threshold and interpolation length.](images/settings-sample.png)

- **Graph width** offers 17, 33, 65 or 129 frames. The default is 33. **Fit scale to visible samples** starts off, so the graph opens at full scale.
- **Repair context** plays 0.05, 0.25, 0.5, 1 or 2 seconds on each side of the repair. The default is 0.25 seconds.
- **Minimum sample jump** starts at 0.4. Enter a positive amplitude difference. Lower values find smaller jumps.
- **Interpolation length (frames)** starts at 1 and accepts 1 to 8192 frames. Interpolation is available only where the full span fits between two samples.

#### Analysis

- **Find Audio**, **Automatic markers**, **Analysis pauses** and **Batch split** have separate detection settings. **Copy From** takes a copy of another tool’s values. Later changes affect only the tool you edit.
- **Find Audio** starts at −40 dBFS with **Find silence** off. **Automatic markers** also starts at −40 dBFS and merges gaps shorter than 0.5 seconds. Both accept a single frame and use **Any selected channel**. **Analysis pauses** starts at −50 dBFS, two seconds and **Combined RMS**. **Batch split** starts at −40 dBFS, 0.05 seconds and **All selected channels**.
- Set **Channel rule** to **Any selected channel**, **All selected channels**, **Combined RMS** or **One channel**. For one channel choose its **Channel number** (1–32, initially 1). **Threshold (dBFS)** accepts −150 to 0 and **Minimum duration (s)** accepts 0–3,600. Analysis pauses uses −90 to −12 dBFS and 0.1–60 seconds.
- **Merge gaps shorter than (s)** joins nearby runs. **Leading padding (s)** and **Trailing padding (s)** extend matches into the available audio. Each accepts 0–3,600 seconds. **Hysteresis (dB)**, from 0 to 60, separates the levels for entering and leaving a match. These four values start at zero except for the automatic marker gap. In **Analysis pauses**, **Count Pauses** checks 100 ms RMS windows in the selection. With no selection it checks the whole sound or project mix. In Project Settings the count uses the named project even if you switch documents. Choose **Cancel Count** to stop it.

![Find Audio settings with channel, level, duration, gap, padding and hysteresis controls.](images/find-settings.png)

In **AUdit → Settings… → Editing → Analysis**, you can position the analysis pane, adjust the search criteria and choose what you hear when you audition a finding. Run the analysis again after changing a threshold.

##### Editor pane and finding auditions

- **Always place analysis below the editor** is off by default. The pane opens beside the editor when there’s room and below it in smaller windows. Turn this on to keep the pane below the editor at any size.
- **Show finding ranges on waveforms and tracks** starts on. Pick a finding to see its span on the waveform or timeline. Turn it off to hide the spans. Use the finding's selection command to set the edit brackets.
- **Announce completed analyses** starts on. VoiceOver says when the work is done and how many results it found. Turn it off to check the list on your own.
- **Start auditions with Dialogue Focus** is off by default. Turn it on to bring speech forward during playback of a finding. The recording stays unchanged.
- **Lead-in (seconds)** and **Lead-out (seconds)** control how much of the surrounding audio you hear. Each defaults to 0.3 seconds and ranges from 0 to 10 seconds in steps of 0.1. To check a clipped syllable in context, try 1 second before and 0.5 seconds after. Looping repeats only the finding.

##### Search and repeated takes

- **Sound similarity processing** controls which hardware Core ML can use to find sounds that match an example. Leave it on **Automatic** or limit processing to **CPU and Neural Engine**, **CPU and GPU** or **CPU only**.
- **Sound similarity** sets the minimum score for a match to an example sound (65% by default). **Topic similarity** sets the minimum score for a transcript passage to match the meaning of a phrase (45% by default). Both range from 0% to 100% in steps of 5%. Raise the threshold to exclude weak matches. Lower it if the search misses a sound or passage you expected to find.
- **Minimum repeated words** sets how many consecutive words two takes must have in common. Choose 2 to 8 words. The default is 3. Try 5 if you find too many short phrases such as “and then we”.
- **Ranked search results** limits the number of sound or topic matches to 24 by default. Choose a limit from 1 to 200. Increasing the limit shows more results only if they meet the similarity threshold.

##### Analysis recipes

![Analysis settings with the editor pane options and the controls for naming, saving and editing an analysis recipe.](images/settings-analysis.png)

- **Recipe** starts at **Current settings**. Set the checks and thresholds you need, enter a **Recipe name** and choose **Save New**. Choosing a saved recipe restores its values, including speech language, sound recognition, similarity, repeated words, ranking, pause detection and measurement settings. In **Project Settings**, these changes apply to that project.
- Select a saved recipe to see its controls. **Reload** discards changes since you last saved that recipe. **Update…** replaces its stored values after confirmation. To **Rename**, enter an unused name first. **Delete…** removes the named copy after confirmation. Existing results keep their original criteria. After you save, rename or delete a recipe, keyboard focus returns to **Recipe**.
- **Processing stage** starts at **With effects**. **Bypass rack and inserts** uses the waveform before its rack, or bypasses project track and master inserts while preserving clip edits, gain and automation. If the rack changes the length or format, use **With effects**.
- **Channels for new runs** defaults to **As selected**. **All channels**, **First channel** or **Second channel** overrides the current choice when you start a run. Choose an available channel on every source track.
- **Finding order** starts at **Time**. Choose **Highest confidence** to put scored matches first or **Category** to group similar results. Ties follow time order.
- **Loudness target (LUFS)** starts at −23 and accepts −60 to 0. **Tolerance (LU)** starts at 1 and accepts 0 to 20. With those defaults, integrated loudness between −24 and −22 LUFS meets the target.
- All **Checks for recording quality and playback review** start on. Choose any combination of **Full-scale samples**, **Dropouts**, **Channel balance and polarity**, **Quiet passages**, **Level changes and fades**, **Room tone** and **Peak, RMS and frequency**. **Transcribe speech** and **Recognise sounds** apply to playback review. The individual speech and sound commands remain available.

![Analysis checks for measurement, recording quality and playback review.](images/analysis-recipes.png)

##### Recording quality

- **Loudest passage window (seconds)** sets the length of the passages AUdit compares. AUdit ranks overlapping passages by the mean square of the samples in the chosen channels. Choose 0.05 to 10 seconds in steps of 0.05. Try the default of 0.4 seconds for a loud syllable or 2 seconds for a whole phrase.
- **Minimum pause (seconds)** starts at 2.0 and accepts 0.1 to 60 in tenths. **Quiet passage ceiling (dBFS)** starts at −50 and accepts −90 to −12 in steps of 1. A quiet passage needs to stay at or below that RMS level for the set time. If the noise floor is near −45 dBFS, try a ceiling of −42 and a minimum of 1 second. Listen to the matches. Raise the minimum to skip short breaths.
- **Minimum dropout (milliseconds)** sets the shortest gap to flag. Choose 1 to 500 ms. The default is 5 ms. AUdit looks for up to half a second of digital silence between active samples on the same channel. Lower the minimum to catch shorter interruptions.
- **Minimum consecutive full-scale frames** sets how long a channel must reach or exceed full scale. Choose 1 to 128 frames. The default of 1 catches a single sample. Try 3 or 4 to look for sustained clipping.
- **Significant level change (dB)** starts at 9 and accepts 1 to 60. A change in RMS level of this size can flag a rise, a fall or a fade. Lower the setting to find smaller changes.
- **Channel imbalance (dB)** sets the level difference to flag when one channel of a pair stays louder than the other for at least half a second. Choose 1 to 60 dB. The default is 6 dB. A lower value can help you compare two microphones recording the same source. Check the stereo image before correcting an imbalance. A performer may be off centre by design.

##### Caption delivery

These checks apply to caption files and leave the Mac’s caption appearance alone. They never change wording or times when a file opens.

- **Maximum lines** defaults to 2 and accepts 1 to 12. **Characters per line** defaults to 42 and accepts 1 to 240. **Reading speed (characters/s)** defaults to 20 and accepts 1 to 100. Speaker names and translations count when included.
- **Minimum duration (seconds)** starts at 1 and accepts 0 to 60. **Maximum duration (seconds)** starts at 7 and accepts 0.1 to 600. The maximum cannot be below the minimum. **Minimum gap (seconds)** starts at 0.08 and accepts 0 to 10. Overlaps are reported separately.
- **Caption timebase** defaults to **Milliseconds**. To check video boundaries, choose 23.976, 24, 25, 29.97, 30, 50, 59.94 or 60 fps. AUdit flags boundaries between frames without moving them.
- **Preferred caption format** starts at **SubRip (.srt)**. Choose **WebVTT (.vtt)** for web players. **Include speaker labels in caption files** starts on and uses stored source names where available.

![Caption delivery settings for file type, time format, speaker labels and reading limits.](images/caption-delivery-settings.png)

##### Speech and captions

- **Transcription language** starts with the Mac's locale. Choose the language and region you hear in the file. The list shows the speech options for this Mac.
- **Translation language** starts at English. Choose the language you want for draft captions. For a French interview with English captions, choose French for the source and English here.
- **Speech detection sensitivity** offers **Low**, **Medium** and **High**. It starts at Medium. Try High if the search misses soft speech. Use Low if it flags noise as speech.
- **Minimum sound confidence** sets the threshold for labelling a sound. The default is 60%. Choose 0% to 100% in steps of 5%. Raise the threshold to exclude uncertain labels or lower it to include more possibilities.
- **Room tone ceiling** limits the level of passages suggested as room tone. The default is −35 dBFS. Choose −90 to 0 dBFS in steps of 1 dB. Lower the ceiling for quieter passages. Listen for breaths, speech or bumps before using a passage as a noise sample.
- **Live captions and history while recording** starts off. Pick the transcription language first. Turn this on before a supported take to get timed text and keep events such as pauses, markers, levels and warnings.
- **Follow playback in caption editor** starts on. See the caption at the point you hear in playback or an audition. Turn it off to hold your place while you edit text.
- **Use system caption appearance** starts on. Captions use the Mac's caption font, relative size, colours and opacity. Turn it off to use the app's body text.
- Expand **On-device availability** to check the selected **Speech language** and **Translation pair**. The status changes as you choose languages. For speech, look for an installed model, an available download or an on-device recogniser. For translation, check that the pair is installed or available to download. AUdit also identifies unsupported choices and warns when both languages are the same.

- **Apple Intelligence** reports whether it’s ready and gives a reason if it’s unavailable. **Spatial Audio Mix** reports whether this Mac supports it. **Musical structure** requires macOS 27 or later.

##### Align Recording and Restore Speed

![Analysis settings for timing corrections with the starting channel, reference frequency, interval, search width and confidence.](images/settings-timing.png)

These choices apply when you next open [Align Recording](#align-two-recordings-of-the-same-performance) or [Restore Speed](#correct-a-transfer-that-changes-speed).

- **Analysis channel** defaults to Channel 1. Choose a channel from 1 to 32. If it’s missing, AUdit selects the last available channel and tells you.
- **Reference tone (Hz)** defaults to 3150. Choose 200 to 50000 Hz for Restore Speed. Check the frequency when it exceeds 45% of the sample rate. AUdit lowers it to that limit when possible.
- **Match interval (seconds)** defaults to 5 and accepts 0.1 to 600. **Search either side (seconds)** defaults to 1 and accepts 0.001 to 30. Use a wider search if two recordings start farther apart.
- **Minimum match confidence** defaults to 55%. Choose 0% to 100% in steps of 5%. Align Recording leaves weaker matches out until you include them.

### Playback

- **Stop** defaults to **Stop in place**. Choose **Return to playback start** to go back to the point where you started. **At the end of a selection** defaults to **Stay at the finish**. The other choices are **Return to selection start** and **Return to previous position**. **Pause between passes (seconds)** accepts 0–60. Zero, the default, repeats without a gap.
- Under **Ruler scrubbing**, **Drag feedback** starts at **Standard**. This keeps the usual waveform gestures and the project’s scrub switch. Choose **Silent** to move without listening, **Snippets** to hear a short passage around each position or **Continuous varispeed** to follow the drag speed and direction. Command-drag switches Standard or Silent to Snippets for one drag, or either audio mode to Silent. Release to stop.
- **Snippet length (seconds)** starts at 0.105 and accepts 0.01–2. **Scrub gain (dB)** starts at 0 and accepts −60 to 0. **Maximum scrub speed** offers 0.25×, 0.5×, 1×, 2×, 3× and 4× (default). These settings leave ordinary playback and saved audio unchanged.

![Drag feedback, snippet duration, gain and maximum speed for ruler scrubbing.](images/scrub-settings.png)

- Under **Audition context**, each tool starts at **Tool setting**. **Selection Ends** and **Timing comparisons** use 0.25 seconds on each side, **Take joins** 0.35 and **Crossfade Clipboard** two seconds. **Sample Editor** and **Analysis findings** follow their own context settings. **Marker auditions** use bracket preview and **Compare Edit** uses cut preview.
- Choose **Bracket preview** or **Cut preview** to follow that setting, or **Separate times** to enter **Before** and **After** in seconds, from 0 to 3,600. **Loop** is off and **Pause** starts at zero seconds. Pause applies only while looping and can be as long as 60 seconds. A preview stops at the available audio.

![Audition duration and loop choices for each tool.](images/context-settings.png)

- **Bracket preview (seconds)** sets how much audio you hear before a bracket or around a loop point. The default is 3 seconds. Under **Cut preview**, **Use bracket preview duration on both sides of a cut** is on by default. Turn it off to set **Before cut (seconds)** and **After cut (seconds)** independently. Both default to 3 seconds. Try 0.5 seconds before and 2 seconds after to hear how a sentence picks up after a cut.
- **Possible abrupt join threshold (dBFS)** starts at −24 dBFS. The cut report checks the sample on each side of the join. Lower the threshold to flag a smaller jump between the samples.
- **Seek distance** sets the arrow key step and starts at 10% of the view. **Skip distance** sets the Skip step and starts at 5 s. Set either in percent of view, seconds, milliseconds or frames. The jumps in **Transport → Navigate** keep the times in their names.
- **Rewind and fast-forward when paused** defaults to **Hold to wind**. Release the key to pause at the new position. **Jump one step silently** moves by your seek distance and stays paused. With **Keep winding**, press once to start and press Space when you reach the point you want. Set **Rewind speed** and **Fast-forward speed** independently from 0.125× to 16×. Both default to 3×.
- In **Play regions and repeats**, **Play 1**, **Play 2** and **Play 3** default to **Entire file**, **Selection** and **Continue to end**, respectively. For each command, set **loop passes** to a number from 0 to 999. The default plays the range once. Zero repeats it until you stop playback. See [Transport and playback ranges](#transport-and-playback-ranges) for the other ranges.

![Playback settings with region and loop choices for the three Play commands.](images/settings-regions.png)

### Recording

- **Waveform recording** and **Dictation** show **No preference** at first. Expand either row to set **Input** and **First channel**. Turn on **Record stereo pair** to include the next channel. Collapse the row to check the saved input and channels. If the input is unavailable, AUdit keeps the choice for when you reconnect it. Both use the sound’s sample rate.
- New tracks use the waveform input at the project’s sample rate. To choose a different input, turn on **Choose a separate input for new tracks** and expand **New project tracks**. Set **Input** and **Channels**. On an input with at least three channels, you can choose **Multiple channels** and set **First channel** and **Channel count**.
- **Monitor hardware input on newly created tracks** starts off. Turn it on to start each new track with monitoring enabled for its hardware input. This leaves arming and existing tracks alone.
- **Skip unavailable inputs on armed tracks** starts off. Turn it on to record the available inputs. [Check which tracks will record](#check-which-tracks-will-record) before you start. An armed track with no source still needs an input. **Record without software monitoring if the output is unavailable** starts off. Turn it on to continue with dry inputs when the live output is missing or unconfirmed. The cue and backing audio then use playback.
- **Recording folder** determines where AUdit keeps recoverable takes. Choose a folder or select **Reset** and confirm to restore the default. The Recording and Storage panes share this setting.

#### Before recording

- **Count-in** starts at **Off**. Set 1 to 16 beats, or choose zero to turn it off again. **Tempo** appears when the count-in is on. It starts at 120 and takes 20–300 beats per minute.
- **Pre-roll (seconds)** plays up to 30 seconds of audio before the take. It starts at zero. Use Stop to cancel before the take starts.
- **Show recording countdown** starts on. For a count-in or pre-roll, the controls show the beats or time left. They show **Recording** when the take starts.
- Expand **Waveform Record button** to turn on **Use Record Dictation for the waveform Record button**. The button then punches in at the playhead using the dictation input. By default it opens the source chooser. Both recording commands remain available in **Transport**.

![Recording settings with the waveform Record button and input warnings expanded.](images/settings-warning-inputs.png)

#### Input warnings

- Expand **Input warnings** and set **Recording type** to **Waveform**, **Dictation**, **Tracks** or **Quick Recording**. Each uses the waveform thresholds until you turn on **Separate warnings** for that type. The separate settings start with the same factory values.
- **Record input warnings** saves the affected channel and position in the take when the input reaches full scale, stays quiet or appears to drop out. It works even with captions off. **Show live input warnings** displays those warnings in the recording controls during the take. Both options are on by default.
- **Quiet input threshold (dBFS)** sets the level below which an input counts as quiet. Choose −100 to −20 dBFS. The default is −60 dBFS. **Quiet input warning delay (seconds)** sets how long a channel must stay quiet before a warning appears. Choose 0.25 to 30 seconds. The default is 2 seconds.
- **Minimum live dropout (milliseconds)** sets the shortest period of digital silence between active samples that AUdit flags as a possible dropout. Choose 1 to 500 ms. The default is 5 ms. Pausing recording restarts both the quiet input and dropout checks. A pause does not count as silence.

#### Take files and recovery

- In **Take names and file splitting**, **Take name prefix** defaults to **Take**.
- **Take name pattern** starts blank. Leave it blank for the prefix, date, time and unique identifier. Use `{prefix}`, `{track}`, `{date}`, `{time}` and `{counter}` in any order. Date and time use UTC. Multiple tracks share one take folder.
- **Split take files** defaults to **One file**. **By duration** uses **Seconds per part** from 1 to 604,800 (default 3,600). **By file size** uses **Maximum MB per part** from 1 to 1,000,000 (default 1,000).

![Take name pattern, example filename and the option to split a take into parts.](images/settings-takes.png)

- Under **Input timing correction**, **Project offset (frames)** defaults to zero. Enter −768,000 to 768,000 frames. AUdit adds this value to the local input correction for project recordings. **Offset units** defaults to **Frames**. Enter the same range in **Offset (frames)** or choose **Milliseconds** and enter the equivalent in **Offset (ms)**. **Save Correction** keeps the date, route and buffer sizes on this Mac. [Measure the offset](#set-listening-destinations-and-input-timing) again if the route no longer matches.
- Under **Quick Recording and triggers**, **Show AUdit Recording in the menu bar** starts off. **Quick Record** uses the Mac’s sound input until you save a preset. Use **New Preset…**, **Edit Preset…** and **Delete Preset…** to manage the list. Choose **Default Quick Record preset** to set the input, channels and sample rate for [Quick Record](#start-a-quick-recording).
- Under **Recording history and recovery**, choose which events to keep, how long to keep them and when to remove archived takes. **Review Recoverable Takes…** opens the same list as in **General → Recovery**.

### Audio

Choose where to hear the editor under **Playback device** and the live input under **Monitor input device**. Both default to **Follow Mac output**. To keep either route on a particular device, select it by name. **Playback channels** and **Monitor input channels** default to **Device layout**. You can choose a left and right pair for either route.

Use **Test Left** and **Test Right** to check each route. **Device status** shows the device name, sample rate and buffer size. **Device-reported output latency** gives the device’s own delay in frames and milliseconds. Effects and other processing can add to that delay.

**Playback channel mode** controls how you hear a stereo sound or mix. **Stereo** preserves left and right by default. **Mono** averages the two channels and sends the result to both sides. **Left to Both** or **Right to Both** lets you hear one side in both ears. The mode in **Transport → Playback Output…** follows the active project. A change to the mode takes effect during playback. Choose **Use AUdit Setting** in the panel to follow the application setting again. Neither choice changes the source, channel selection, exports or input monitoring.

In **Output behaviour**, **Requested buffer (frames)** defaults to **Device setting**. Choose 32, 64, 128, 256, 512, 1,024 or 2,048 frames. A smaller buffer can reduce delay. Increase it if playback breaks up. AUdit requests the new size when playback or monitoring next starts. The change can affect other apps using the device.

**Use the Mac output if the playback device is missing** starts off. Turn it on to use the Mac output and its channel layout until the requested device returns. **Refresh Devices** checks the available outputs again.

**Equipment roles** starts empty. Choose **Playback role** or **Monitor input role** to use a [local mapping](#set-listening-destinations-and-input-timing). **Allow live inputs on this output and channel pair** starts off. Confirm the output after checking both sides.

- In **Level meters**, set **Signal** to **Source** (the default), **Input**, **Track** or **Master**. **Source** measures the waveform before listening controls. **Input** measures incoming audio before monitoring. **Track** measures the louder side after gain and pan. **Master** measures each side of the mix before listening volume, balance and channel mode. **Use source settings** is off for each of the other signals. Turn it on to follow Source and off to recover the separate choices.
- Expand **Meter example** to see the scale, current and held readings for a silent example. Changing a setting updates the example. Start playback or the input check again to apply changed track, master or input settings.
- **Channel meters**, **Input meters**, **Track meters** and **Master meters** default to **Sample peak**. Choose **True peak** to include estimated peaks between samples, **Root mean square** for average signal level, or **Momentary loudness** for the last 400 ms of each channel. **RMS averaging** offers 50 (default), 100, 200, 300, 400, 500 or 1,000 ms.
- **Meter units** use dBFS for sample peak and RMS, dBTP for true peak and LUFS for momentary loudness. For a relative reading, choose dB or LU relative to the reference. **Meter reference** defaults to −18. Choose −9, −12, −14, −16, −18, −20, −23 or −24. A reading of zero then marks the reference level. Clipping still refers to full scale.
- **Meter floor** sets the bottom of the scale to −24, −48, −60 (default), −72, −96 or −120 in the absolute units.

![A true peak meter example and separate settings for source, input, track and master signals.](images/settings-meters.png)

- **Source peak hold** keeps the highest reading **Until reset** by default. You can limit the hold to 1, 3, 5 or 10 seconds. **Reset source peak hold when playback stops** is off by default. Turn it on to clear the reading on Stop or choose **View → Reset Peak Hold** to clear it at any time. The other signals have the same hold choices. **Overload reset** defaults to **With the hold**. Choose **When stopped** or **Manually** to clear overloads separately. With **Manually**, stopping playback can clear the peak while **HELD** stays on. VoiceOver says “no hold, held overload” until you clear the overload or the meter receives another reading. For a single source channel, track or master channel, use the circular arrow beside its meter. The button stays available until both the peak and any overload warning are clear. Control-clicking the meter offers the same action as **Reset Track Hold** or **Reset Channel Hold**. In Keyboard Shortcuts, search for **Reset Track Hold** to assign a key to the current track.

### Appearance

- **Time ruler origin** and **Second ruler origin** start at **Project**. Choose **Source** to count from the start of the original audio in the selected project clip. Without a selected clip, source frames count from zero in the document. **Second ruler** starts **Off**. Both rulers offer **Minutes and seconds**, **Seconds**, **Sample frames** and **Timecode**.
- **Timecode display rate** starts at **Document**. Choose 23.976, 24, 25, 29.97, 30, 50, 59.94 or 60 fps. The 29.97 and 59.94 rates also offer **DF** for drop-frame labels. This changes the display only. **Playhead line** and **Grid lines** start **Solid**. **Preview line** starts **Dashed**. Each also offers **Dotted** and **Dash and dot**.
- Under **Spectrogram**, **FFT size** starts at **Automatic**. Choose 256, 512, 1,024, 2,048, 4,096, 8,192 or 16,384 points. A larger size separates nearby frequencies but spreads short events across more time. **Window** offers **Hann** (default), **Hamming**, **Blackman** and **Rectangular**. **Overlap** starts at **Automatic**, adapting to zoom. Choose 0%, 25%, 50%, 75% or 87.5% for a fixed step. At wide zooms AUdit samples up to three windows per column.
- **Frequency scale** starts at **Logarithmic**. Choose **Linear** for equal spacing in hertz. **Low frequency (Hz)** starts at 20. **High frequency (Hz)** starts at zero, meaning half the sample rate. Both accept 0–384,000 Hz. Logarithmic views start above zero. AUdit adjusts the range if the file cannot show both limits.
- **Level floor (dBFS)** starts at −90 and accepts −160 to 0. **Dynamic range (dB)** starts at 90 and accepts 1–180. A smaller range makes more sounds reach the brightest colour. **Palette** offers **Jade** (default), **Heat**, **Greyscale** and **High contrast**. These choices leave the repair settings alone.

![Time rulers, guide patterns and spectrogram settings.](images/ruler-settings.png)

- **Transport** places the waveform controls at the **Bottom** by default. Choose **Right side** to move them beside the waveform. They return to the bottom if the window is too narrow. Choose **Hidden** to work with the **Transport** menu or keyboard shortcuts alone.

- **Show Transport Controls** and **Show Selection Playback Controls** both start on. You can also toggle them in the View menu. A saved layout remembers both choices. The times and meters stay visible when you hide the buttons.
- **Automatically tile document windows when a document opens or closes** is off by default. Turn it on to arrange editor windows on the same screen. **Show full-file overview** and **Show level meter** are both on by default.
- **Waveform** defaults to Jade and **Selection** to Blue. For either colour, choose Jade, Blue, Amber or Monochrome. **Channel arrangement** defaults to **Stacked channels**. Choose **Overlaid channels** to compare the traces on a single scale.

- **Time ruler** shows **Minutes and seconds** by default. Choose **Seconds** or **Sample frames** for a single unit. **Amplitude ruler** defaults to **Hidden**. Choose **Linear** or **Decibels full scale** to show a scale beside the waveform.
- **Editor text size** starts at **Standard**. **Large** and **Extra Large** scale rulers, track and meter labels, readouts and transport controls. **Transport button labels** offers **Automatic**, **Icons** and **Text and Icons**. Automatic shows text at the two larger sizes when there is room.
- **High-contrast editor guides** draws stronger lines for the playhead, brackets, focus and ruler. It starts off. The Mac's Increase Contrast setting can turn this on. **Differentiate waveform channels by pattern** gives each overlaid trace its own line style and adds a legend. It starts off. The Mac's Differentiate Without Color setting can turn this on. With patterns on, more than four channels go in separate lanes.
- **Always show numeric meters** starts off. Turn it on to see current levels at the standard text size. Both larger text sizes show the value. VoiceOver reads the current and held levels. After you clear a hold, VoiceOver says “no hold” until the next reading. A held level of −∞ means the meter measured silence. **Show clipping indicators** starts on. **CLIP** means an overload is present. **HELD** marks an earlier overload.
- In a project with several tracks, **View → Track Header Controls…** sets what shows in expanded headers. **Mute**, **Solo**, **Input setup and arm**, **Track Settings** and **Level meter** each start on. Projects can override these choices. See [Choose which controls appear in track headers](#choose-which-controls-appear-in-track-headers).
- **Open documents at a fixed zoom** is off by default, so the whole file fits in the window. Turn it on and set **Opening view (seconds)** to choose how much audio to show. The default is 10 seconds.

- **Playhead scrolling** defaults to **Editor default**, which turns pages in a waveform and centres the playhead in a project. Choose **Turn pages**, **Centre when playhead leaves view** or **Keep view still** to use the same behaviour in both editors. Keep the view still to inspect one passage while you listen to another.
- **Overview height** defaults to **Automatic**. You can request 22, 36, 48, 64 or 96 points if space permits. **Selection bracket thickness** ranges from 1 point (the default) to 4 points. **Start bracket colour** defaults to Blue. For **Finish bracket colour**, keep **Match start bracket** or choose a separate colour.
- In **Waveform and selection**, turn on **Show waveform example** to check the colours against a short waveform. The text below it gives the colours and line thickness. Strong guides use white brackets at least three points wide. The example starts hidden and makes no sound.

![A jade waveform with a blue selection, a square blue start grip and a diamond amber finish grip.](images/waveform-colours.png)

- **New track height** starts at **Automatic**. Choose a height from 64 to 280 points in steps of 12. **Expand track headers when opening a project** starts on. The five **Show** switches for Mute, Solo, input setup and arm, Track Settings and the level meter also start on.

- **Show project overview**, **Open the inspector** and **Open the Analysis pane** start off. Restoring a layout docks a saved inspector even if you saved it in a separate window.
- To save a layout, make the document active, arrange its controls and choose **Display → Saved layouts on this Mac**. Enter a unique **Layout name** and choose **Save Layout**. The library is available to all documents on this Mac.
- Choose **Restore Layout** and a name to apply the saved toolbar, transport, selection playback controls, track headers, meters, panels and display settings. AUdit fits the window to the current screen. Save the project to keep its display choices. They still work on another Mac without the named layout.
- To remove a name from the Mac library, enter it under **Layout name** and choose **Remove Layout**. Projects that use its settings keep their own copies. Layouts stored in older projects appear under **Saved in this project** in the Restore menu.

Project toolbars are independent. Customise the toolbar in one project and save the project to keep that button order. Restoring a layout in a project leaves other open projects alone.

![Appearance settings showing the window controls and the shared layout library.](images/saved-layouts.png)

### Files

- **New M4A documents** defaults to **AAC**. Choose **Apple Lossless** to use lossless compression when saving a new waveform as MPEG-4 Audio. An existing M4A keeps its codec.
- **Include listening preview in saved projects** starts off. Turn it on to save up to eight seconds of the mix for Finder Quick Look. The clip travels with a copy of the saved package. **Share Project Archive…** has a separate choice for the preview.

#### Timeline interchange

![Files settings for timeline format, audio, handle length and sample rate.](images/settings-interchange.png)

- **Timeline format** defaults to **Final Cut Pro XML**. You can also choose **AAF** or **OpenTimelineIO**.
- **Timeline audio** defaults to **Editable clips**. **Rendered tracks** and **Rendered mix** apply processing to the audio. [Check the transfer details](#exchange-timelines-with-other-editors) before exporting.
- **Clip handles (seconds)** defaults to 2. Enter zero for just the clip or a positive duration for extra audio on either side. AUdit stops at the source boundaries.
- **Timeline sample rate** defaults to **Project rate on export, 48000 Hz on import**. A fixed rate of 32000, 44100, 48000, 88200, 96000, 176400 or 192000 Hz starts each transfer at that rate. Project Settings affects exports from that project. Importing a new project follows AUdit Settings.

#### Multiple-format exports

- **Default output folder** sets the initial destination in Export Audio. Use **Choose…** to select a folder or **Reset** to restore the default. **Default file and folder pattern** starts at `{format}/{track_name}`. When you export several files, the slash creates a subfolder for each format. With this default pattern a single file goes directly into the chosen folder. See [Export one or more formats](#export-one-or-more-formats) for the other fields.

#### Export setups

**Export setups** starts empty. Save one from [Export Audio](#save-an-export-setup). In **Files**, choose a name to check its format list, scope, name template, conflict and verification choices. **Delete Setup…** asks you to **Confirm Change** or **Cancel Change**. Saving an export setup in a project keeps its library with that project.

#### Default encoder options

Choose a **File type** to set the defaults for new files and exports in that format. You can override them for one job in the export window. In AUdit Settings, **Reset One Option** restores the factory value for the option you select. In Project Settings, it restores the corresponding AUdit setting. Other encoder options keep their values. Projects saved with a complete encoder profile retain all its values until you reset them.

**Reset This Format…** lists the changed encoder options for the selected file type. It leaves other formats and delivery requirements alone. **Dependent options** shows which controls will become available or inactive. For example, switching back to variable quality makes the MP3 target bitrate inactive. Check the list and click **Reset**, or **Cancel** to keep the current values. **Undo Reset** restores just the settings in the list.

![Resetting the MP3 encoder in a project changes the bitrate mode. The review shows which controls become available or inactive.](images/encoder-review.png)

To set a delivery requirement, choose the **File type** and click **Edit FLAC Delivery Specification…** or the equivalent button for your format. Enter the [limits for delivery verification](#verify-exported-files). Each format starts without extra requirements. **Save Specification** keeps your choices for that format. **Cancel** closes the sheet without saving. To allow any value for a particular field, clear it and save. An empty specification saved in a project removes all extra checks for that format in that project. Reset the setting to use AUdit’s requirements again.

![FLAC delivery requirements for 44,100 Hz and a maximum true peak of −2 dBTP in Project Settings.](images/settings-delivery.png)

- **Sample rate** and **Channels** default to **Match sound** where available. The choice of rates depends on the format. Opus shows a fixed **Decoded sample rate** of 48,000 Hz. Choose **Mono** or **Stereo** to change the output layout. See [Set encoder defaults for new files and exports](#set-encoder-defaults-for-new-files-and-exports) for how AUdit mixes channels.
- **Resampling quality** appears when you choose an output sample rate. **Maximum** is the default. The other choices are **High**, **Medium** and **Low**. The setting applies when converting between different rates.
- Expand **Example filename and channel mapping** to see the current pattern and layout applied to a sample 5.1 recording. With **Stereo** or **Mono**, read each input’s contribution as a percentage. The example starts closed and plays no sound.

![The example lists the channels in a stereo downmix of a 5.1 recording.](images/export-example.png)

- **Sample format** starts at **Match source** for WAV, AIFF, FLAC and Apple Lossless. WAV and AIFF offer 8-, 16-, 24- and 32-bit PCM and 32- or 64-bit float. FLAC offers 8-, 16-, 20-, 24- and 32-bit PCM. Apple Lossless offers 16-, 20-, 24- and 32-bit PCM. **Dither when reducing integer precision** starts off. Turn it on to add triangular dither when you drop to a lower bit depth in an integer format.
- For FLAC, **Compression level** ranges from **0 (fastest)** to **8 (smallest)**. The default is 5. Higher settings trade encoding time for a smaller file. At a given sample format, every compression level decodes to the same samples.
- **MP3 mode** defaults to **Variable quality**. On the **Variable quality** scale, 0 gives the highest quality and 9 the smallest file. The default is 2. Choose **Constant bitrate** or **Average bitrate** to set a **Target bitrate** instead.
- **Target bitrate** defaults to **Automatic** for MP3 bitrate modes, AAC and Opus. This lets the encoder choose the rate. For AAC, **Encoder quality** ranges from **Minimum** to **Maximum** and defaults to **High**.
- For Ogg Vorbis, leave **Target bitrate** at **Use quality setting** to adjust **Vorbis quality**. The default is 5.5 on a scale from −1 to 10 in half-point steps. Choose a bitrate to set a nominal data rate instead.
- **Include text tags**, **Include cover artwork** and **Include markers** are on by default where available. WAV, AIFF and FLAC store markers. MP3, AAC and Apple Lossless store [chapters](#export-chaptered-audio).
- With WAV and **Include text tags** on, **Broadcast WAV clock** defaults to **Follow the source**. Choose **Set a new origin** to enter **Start frame at output rate** (initially 0 samples since midnight), or **Remove bext and iXML** to discard the timing chunks and their descriptions.

#### Storage

Expand **Privacy** and choose **Review Privacy…** before sharing a project. In Project Settings, check how many complete source files and saved versions travel with it, whether it has an edit list and how many captions are in the attached analysis. **Keep the last 50 project edits** applies to future edits. Turning it off leaves earlier versions in the package. **Include listening preview in saved projects** is the same switch as in **Files**. It starts off. Turn it off again and save to remove the Finder audio excerpt.

![Privacy Review shows one source recording, the Finder preview enabled and analysis retention disabled.](images/privacy.png)

- **Remember Run Command searches and commands** starts on. Turn it off to hide earlier searches and stop adding to the lists. Your pins still work. To erase the lists, use **Clear Recent Searches and Commands** in Run Command.
- **Keep analysis between scopes and with new takes** starts on. Turn it off to stop keeping results when you switch tracks, channels or revisions. New take folders then exclude captions and detected sounds even when you keep recording history. You can still save an analysis or attach it to a project yourself.
- Changes take effect immediately. **Done** closes the review. The switches leave existing files and essential recovery data in place. Check the audio and [review the archive](#share-and-work-from-finder) before sending it. A redacted copy still contains everything you can hear in the mix.

- **Remember waveform sessions** starts off. Turn it on to keep the playhead, zoom, selection, channel choice, pending review and undo history when you close a saved waveform. Turning it off stops saving and restoring sessions. **Manage Saved Sessions…** lists the stored copies on this Mac. You can move individual sessions to the Trash, including any deleted audio they contain. [Resume a waveform session](#resume-a-waveform-session).
- **Scratch folder** holds temporary files for editing and processing. A change applies to the next operation. Work already under way keeps using the original folder. AUdit uses the Mac’s temporary folder by default and falls back to it if the chosen drive is unavailable. **Recording folder** holds recoverable takes. **Scratch disk** and **Recording disk** show the free space on each drive. Use **Choose…** to set a folder or **Reset** to restore its default.
- **Minimum free space before recording (MB)** sets how much space must be available before a take can start. The default is zero.
- **Save recording history with new takes** starts on. Turn it off for a project to omit the local event log, including captions. You can still review warnings from the latest take in the editor. The raw audio, routes and final recording status remain available for recovery.

![Local storage controls for the waveform cache and retention periods.](images/settings-storage.png)

- In **Local storage**, **Waveform cache (MiB)** sets a memory limit for reusable waveform summaries. Choose 0 to 1,024. The default is 32. Zero disables reuse. Open **Review Local Storage…** to check each category’s size, location, oldest date and retention. **Clear Waveform Cache** releases summaries. AUdit can rebuild them from the audio. Choose **Refresh** to check again.
- **Keep waveform sessions**, **Keep recorded levels and warnings** and **Keep recorded captions and sound analysis** each default to **Indefinitely**. Choose 7, 30, 90 or 365 days. At launch AUdit moves expired sessions to the Trash and removes expired events from eligible take histories. Reviewing recoverable takes checks the selected recording folder again. Open sessions, pending edits, rack originals, interrupted takes and markers are protected. Archived histories stay intact for verification. These limits leave project analysis and files you saved yourself alone.

![Local storage showing the waveform cache, saved sessions, protected originals, recordings and the caption data within recording history.](images/local-storage.png)

- In **General → Recovery** or **Recording → Recording history and recovery**, open **Review Recoverable Takes…** and select a take. Depending on the recording, you can choose **Audition**, **Recording History…**, **Restore to Project…**, **Archive Take…** or **Reveal in Finder**. In **Recording History…**, filter the log with **Show events**, select an event and choose **Audition Event**. **Stop Audition** or **Done** ends playback.

### Effects

![Effect preview and A/B listening settings.](images/settings-effects.png)

Use **AUdit → Settings… → Effects** to set up previews, choose the initial settings for each effect and manage plug-in folders and editors.

#### Effect preview and starting values

- **Preview duration (seconds)** defaults to 8. Enter a length from 0.001 to 3,600 seconds and press Return. The excerpt ends at the selection boundary unless the effect adds a tail.

- **Preview from** defaults to **Selection start**. Choose **Playhead within selection** to start at a particular point or **End of selection** to hear the last part. For example, to check the tail of a fade-out, set a duration of 4 seconds and choose **End of selection**. In a waveform plug-in preview, you can hear echoes from earlier in the selection even when the preview starts partway through it. Turn on **Loop effect previews** (off by default) to repeat the passage as you adjust the effect.
- **Show preview measurements** displays **Measure A/B** in effect previews. **Include integrated loudness** adds a LUFS reading when the passage supports it. Both switches are on by default. Turn off the second to measure peak and RMS alone.
- Under **Starting values**, choose a built-in **Effect**. **Start effect with** defaults to **Last applied values**. Until you apply the effect for the first time, it opens with the factory settings. Choose **Factory default** to use those settings every time or choose a factory or saved preset. For example, if you use the same microphone for many takes, save its EQ settings as a preset in the effect window and select it here.
- In **Project Settings…**, choosing a preset saves its parameters with the project. A preset of the same name on another Mac won’t change the sound. **Last applied values** remembers the controls you used for the last edit separately. Choosing a different preset doesn’t change those values.
- If the starting preset is missing or incompatible, **Preview** and **Apply to Audio** stay unavailable. Open **Presets** in the effect window and choose another preset or **Reset Parameters**. To change the starting choice for future edits, use **Start effect with** in **Project Settings…**.

![Change Volume reports the missing Dialogue preset and keeps Preview and Apply to Audio unavailable.](images/preset-missing.png)

#### A/B listening

These settings apply to the next effect, chain or rack you open. Use **Listening Options** in the tool to override them temporarily.

- **Match preview loudness** is off by default. **Match by** defaults to **Integrated loudness**, with **RMS** as a fallback for short or quiet sounds. You can also choose **RMS** or **Sample peak** directly. The adjustment never changes the samples you save.
- **Keep position when switching** is on by default. Turn it off to start each version at the beginning of its excerpt.
- **Include other channels or the project mix** is off by default. Turn it on to hear the surrounding mix when previewing selected channels or project material.
- **Effect tails** defaults to **Use preview duration**. Choose **Hear the full tail** to include the decay when the excerpt reaches the end, or **Stop at selection end** to omit the decay after the marked passage. The rack always keeps the original length.

#### Plug-in discovery and editors

- **Preferred editor** defaults to **Vendor interface**, which opens the plug-in’s own controls. Choose **Labelled parameters** to work with the parameters the plug-in exposes using standard controls, the keyboard or VoiceOver.
- AUdit scans installed Audio Unit effects and the standard user and system VST3 folders. Choose **Add VST3 Folder…** to scan a folder of your own. Pick the folder that holds the plug-ins and choose **Add Folder**. Under **Folders**, choose **Remove** and its path to stop scanning it. Reconnect the drive or add the folder again if the list shows it as unavailable.
- **Rescan Changed** checks new and updated plug-ins. **Rescan Plug-ins** checks the full catalogue except manually excluded items. In **Scan results**, select a name to see **Status**, **Version**, the maker and any **Last failure**. A VST3 entry also shows its bundle path in AUdit Settings.
- **Enabled** means the effect is available. **Unavailable** means the installation or folder is missing. **Failed** means the host could not load or scan it. Restore or update the plug-in, then choose **Retry This Plug-in**. Other entries stay available.
- **Disable on This Mac** excludes the effect locally. Choose an **Excluded** entry and **Enable and Retry** to use it again. Restart playback after changing availability. AUdit skips unavailable inserts during project playback and saves their settings unchanged. Bypass them explicitly before exporting without them.
- **Editor for this plug-in** defaults to **Use preferred editor**. Choose **Vendor interface** or **Labelled parameters** to override it. Project Settings can change that choice. Folder access and exclusions stay on this Mac.

![A failed plug-in with its version, last failure and Retry This Plug-in button.](images/plugin-status.png)

#### Generators

Choose **Tone**, **Noise**, **Text to Speech** or **Silence** to set the initial values for that generator. You can change them each time you generate audio. The document’s sample rate limits the highest frequency you can use. **Settings Actions → Reset Section…** restores the defaults and keeps your named punctuation lists.

On **Tone**, open **Phase and channels** to set the starting phase and differences between channels. On **Noise**, open **Distribution, filters and channels** for the distribution, cutoff frequencies, seed and channel signals. On **Text to Speech**, open **Pitch, intonation and punctuation** for those settings and your punctuation lists.

![Tone defaults with the Phase and channels group below the frequency and amplitude controls.](images/generator-defaults.png)

- For tone, noise and silence, **Insertion length** defaults to **Duration**. Choose **Selection when marked** to insert the exact number of marked frames. If there’s no selection, AUdit uses **Duration (seconds)**. The Replace commands always fill the selection.
- For [a tone](#generate-a-tone), **Duration (seconds)** defaults to 1 and **Waveform** to **Sine**. Choose **Pulse** to set **Pulse width (%)** (50 by default) or **Custom harmonics** to enter **Harmonic weights** (initially `1 0.5@90 0.25`).

- **Frequency sweep** defaults to **None**. Choose **Linear** or **Logarithmic** to set **Start frequency (Hz)** and **End frequency (Hz)**. The usual defaults are 440 and 880 Hz. **Starting phase (degrees)** sets the point in the cycle where the tone begins. It defaults to 0. **Amplitude (dBFS)** defaults to −12. **Channel signals** defaults to **Identical**. Choose **Phase offset** to set **Phase per channel (degrees)**, initially 90. Positive and negative offsets are allowed.
- For [noise](#generate-noise), **Duration (seconds)** defaults to 1 and **Noise colour** to **White**. Choose **Custom spectrum** to edit **Spectrum points** (initially `20@-12 1000@0` at standard sample rates). **Source distribution** defaults to **Uniform**. **Gaussian** concentrates more values near the centre.

- **Low cutoff (Hz)** defaults to 0. Leave **High cutoff (Hz)** blank to use half the sample rate. Leave **Random seed** blank for a fresh result or enter a seed to repeat the noise with the same settings. **Channel signals** defaults to **Independent**. Choose **Identical** to use the same noise on each target channel. **Peak level (dBFS)** defaults to −12.
- For [text to speech](#generate-text-to-speech), **Voice language** starts at **Any language** and **Voice** at **System default**. Choose a language and named voice to save the intended narration with a project. If the voice is unavailable, **Use on this Mac** starts at **No replacement**. Choose an installed voice and type some **Sample text**. **Preview Voice** plays the example. **Stop Preview** stops it. **Manage System Voices…** lets you add or remove voices in macOS. The defaults are 50% for **Speaking rate**, 1× for **Pitch**, 100% for **Volume** and **Natural** for **Intonation**. Rising or falling phrase endings change the pitch near a pause.

- **Punctuation** defaults to **Speak none**. Choose **Speak some** or **Speak all** to hear punctuation marks by name. **Use punctuation for phrasing** is off by default. Turn it on to let spoken marks influence pauses and intonation too. With **Speak some**, use **Punctuation list** to select a list and **Punctuation Lists…** to edit it. **Preview length (characters)** limits how much of the script you hear from the beginning. Enter a positive whole number. The default is 240.
- For [silence](#insert-silence), **Duration (seconds)** defaults to 1.

### Accessibility

- **Show help tags** starts on. Point at a control or command to see a short note. Turn it off to hide the tooltips. VoiceOver can still read control names and values.
- **Enable Edit Status readout** starts off. Turn it on to use **Window → Show Edit Status** or **Control+Shift+I**. See [Check the edit status and use VoiceOver](#check-the-edit-status-and-use-voiceover). **Update Edit Status during playback** starts off so you can read a fixed set of values in speech or Braille. Choose **Refresh** to get the current state. Turn on updates to follow playback. **Edit Status positions** starts at **Time** and can use **Sample frames** for the playhead, range and length.
- **Detailed edit confirmations** starts off. Turn it on to hear the exact bracket frame and the length of a deletion, including whether the gap closed.
- **Combine repeated announcements** starts off. Turn it on to hear identical automatic updates only once in half a second. A different message gets through immediately.
- **Pause routine announcements during playback** starts off. Turn it on to listen without routine confirmations, playhead reports or meter readings while playing or winding. You can still ask for a reading. Clipping alerts follow their own switches.
- **Give recording warnings priority** starts on. VoiceOver gives new input problems priority over ordinary level readings. Turn this off to give them the usual priority. Check the warning on screen or refresh **Edit Status** for the last input problem. A new recording clears the previous warning.
- In **Transport state**, choose **Stopped**, **Paused**, **Playing**, **Winding** or **Recording**. Each has its own switches. **Markers added** confirms markers you set at the playhead or brackets in a waveform. It starts off in each state. **Selection start** and **Selection finish** confirm the marks. **Deletion** confirms when you delete a range. **Playhead movement** reports a seek. **Transport changes** names starts, stops and pauses. **Clipping** warns when a peak hits full scale. **Meter readings** gives the level at set times. The factory switches confirm brackets and deletion in all states. They report playhead moves when paused or stopped. **Hear Announcement Example** gives samples for the chosen state.
- **Include times when setting brackets or markers** is off by default. Turn it on to hear the time or frame number with each confirmation. **Held seek announcements** defaults to **First and final position**. You can also hear progress every 0.25, 0.5, 1 or 2 seconds.

- Turn on **Meter readings** or **Clipping** for the transport states in which you want to hear them. **Meter reading interval** offers 0.5, 1, 3 (the default), 5 or 10 seconds. **Repeat clipping warnings** defaults to **Once until reset**. You can repeat the warning every 1, 3, 5, 10 or 30 seconds.
- **Example** shows how a sample position will read as you change the units, precision and order. Choose **Hear Example** to listen to it.
- **Spoken positions** starts at **Seconds**. Choose **Sample frames** to hear frames. For seconds, **Maximum decimal places** starts at 3 and can go from 0 to 6. **Speak Marker**, **Speak Track** and **Speak Channel** start off. Turn on the details you want when they are available. The order starts as Time, Marker, Track, Channel. Use **Move … earlier** and **Move … later** to change the order. **Hear Example** lets you check it.
- **Activity threshold** sets the level at which the waveform overview identifies the first and last active samples. Choose −96, −80, −72, −60 (the default), −48, −36 or −24 dBFS. A lower threshold includes quieter sounds. Choose **Hear Waveform Example** to hear a sample description. Find Audio and analysis use separate thresholds.
- **Tools → Read Aloud** reads values when you ask. **Read Playhead**, **Read Selection Start**, **Read Selection Finish** and **Read Selection Length** give the position or length. Use **Read Selected Channels** to hear the chosen waveform channels. **Read Channel Levels** reads waveform source levels or the project master and selected tracks. It reads the available levels for selected inputs while you record or check them. **Read Selected Tracks** names the chosen project tracks. **Read Clip at Playhead** describes a clip or gap on the focused lane. **Read Edit Target** reads the edit target and the marked range.

![VoiceOver settings for recording warnings, repeated announcements and the events to hear while paused.](images/announcement-settings.png)

- Waveform VoiceOver actions include **Play or Pause**, both bracket marks, **Play Selection**, **Preview Cut** and readings for the playhead, length and channels. On a project timeline, use **Read Playhead** for the current position or **Read Edit Target** for the selected tracks, channels and time. **Preview Cut** is available when the range and tracks allow the cut. It has **Clip Settings…** when the playhead is in an editable clip on the lane. The waveform action menu works at the current position. **Full File Overview** describes the whole file. **Waveform Editor** describes the part in view.

### Keyboard Shortcuts

- **Preset** selects the active set of shortcuts. **Default** is ready to use when you first open AUdit. **Search commands or shortcuts** finds an action by name or key. **Refresh Controls** adds controls from open windows and sheets to the list. When you open or import an older preset, AUdit adds new shortcuts where the keys are free. It keeps your own assignments and leaves shortcuts you removed unassigned.
- **Add Shortcut…** gives the action another key. **Edit Shortcut** changes an assigned key. **Remove Shortcut** drops the key you pick. Record a shortcut or choose the **Key** and check its modifiers. Each slow playback command has a **Held Key** picker. The factory keys use **K** as the held key. Choose **None** to start slow playback with one shortcut. See [Save shortcuts and resolve conflicts](#save-shortcuts-and-resolve-conflicts) for macOS and VoiceOver shortcuts.
- **Filter shortcuts** starts at **All actions**. Choose **New defaults** for additions to the factory layout, **Inherited** for assignments that match it or **Reassigned** for custom keys. **Explicitly cleared** lists actions you removed the last key from. **Unassigned** includes those actions and any others without a key. **Conflicts** shows key clashes. **Unavailable now** checks the current windows and commands. Select a row to find out which window to open or why a control is unavailable.
- Under **Manage**, choose **Duplicate Preset…** to copy the current layout. Enter a unique **Preset name** of up to 80 characters and click **Duplicate**. If a file can’t be imported or exported, the reason appears under **Manage**. Choose **Dismiss** to clear the message. **Restore Default Preset** lets you review the changes before switching back to the factory shortcuts. Your saved presets stay in the menu. **Export Preset…** saves the active set to a file. **Import Preset…** shows a preview of a saved set. Choose **Apply Preset** to make it active. If an older preset needs a new name to avoid a clash, AUdit adds “(Custom)” and a number if necessary.
- **Manage → Warn About VoiceOver Shortcuts** has the same effect as **Warn about VoiceOver shortcut conflicts** in General. It starts on.

## Common editing and delivery workflows

### Clean an interview without moving the music

To remove a cough from a pause, replace it with room tone from the same recording. The replacement takes exactly as long as the cough, so the interview stays in sync with the music.

1. Put the interview and music on separate tracks. Select only the interview track. Find a short stretch of room tone from the same microphone, with no speech or music in it. Mark it and press **Command+C**.
2. Mark the cough, leaving a little room tone on each side. Click **Selection Details** beside the times or choose **Tools → Read Aloud → Read Edit Target** to confirm the track, channels and time range. Choose **Effects → Voice and Censoring → Censor Tone…**, then **Presets → Overwrite with clipboard**. If the copy is shorter than the selection, AUdit repeats it.
3. Turn on **Preview with project mix** and click **Preview**. Listen to both joins. Adjust **Transition (ms)** to blend the room tone into the original sound at each end. Click **Apply**, then play through the passage. The cough should be gone and the music should still be in time. **Edit → Undo** restores the original passage.

For a silent gap of the same length, mark the cough and choose **Edit → Replace → Selection with Silence**. For steady hum or hiss throughout the recording, [use a noise profile](#remove-hum-from-the-right-channel).

Save the project to keep the tracks separate, then [export a mix](#export-one-or-more-formats) for your listener.

### Assemble an audiobook chapter

1. Open the narration and choose **Analysis → Show Analysis Pane**. Choose **Transcribe Speech**, click **Run**, then use **Find Repeated Takes** to locate repeated phrases. To find the next passage after a long gap, choose **Transport → Navigate → Find Audio…**.
2. Listen to both takes. Mark the one to remove and press **Option+P** to preview the cut. Check that the pause between the remaining words sounds natural, then cut. If the join clicks, try **Edit → Selection → Blend at Bracket…**. To check several joins together, [stage the cuts](#review-an-interview-from-the-keyboard) before applying them.
3. Compare levels in **Analysis → Amplitude Statistics…**. If your publisher specifies a loudness target, use **Effects → Volume and Fades → Loudness…**. Preview the change, apply it and measure again.
4. Place a named marker at the start of each chapter with **View → Markers → Add or Move Marker…**. Choose **File → Export Audio…**, expand **Advanced Options**, set **Range** to **Between markers** and turn on **Export each consecutive marker interval**. Choose a format and use `{marker_number}-{marker_name}` as the **Name template**. Check the order in **Review Outputs** before you export. To keep the chapters in one file, [export chaptered audio](#export-chaptered-audio).

### Prepare tracks for someone else's mix

1. Select the tracks to send. Choose **File → Export Selected Tracks…** and set **Range** to **Entire project**. **Tracks** defaults to **Separate selected tracks**. Each file starts at project time zero.
2. Turn on **End all files at the project end frame** if the files must end together. This adds silence to shorter tracks and cuts off any effect tails beyond the project end. Leave it off if the mixer needs those tails.
3. Choose a lossless format, sample rate, sample format and channel layout. In **Review Outputs**, check that you have one file per track. Choose **Export**.

Each file includes the track’s processing up to the master stage. For dry tracks, bypass the inserts and check gain, pan and depth. For the original recorded audio, look for the take in **Review Recoverable Takes…**. Keep the project if you’ll need the arrangement again.

### Make a listening copy and a preservation copy

1. Choose **File → Export Audio…** and expand **Advanced Options**. Set **Range** to **Entire sound** or **Entire project**. For a project, set **Tracks** to **Project mix**. Under **Output formats**, tick **FLAC** and **MP3** and clear **WAV**.
2. Select the FLAC row to check the sample format, compression and markers. Match the source rate and channel count. Select the MP3 row to set its bitrate or quality, tags and artwork.
3. Choose a **Location** and enter `{format}/{track_name}` in **Name template** to make a folder for each format. Turn on **Verify Exported Files**, check both paths in **Review Outputs** and choose **Export**. Check the lengths and channel counts in **Verification Results**.

Keep the original file or project for future edits. A lossless copy of a mix can’t recover separate tracks or samples lost in a format conversion.

### Repair one microphone in a multichannel file

1. Open the recording as a waveform. Choose **Edit → Channels → Select Channels…** and select only the microphone you want to repair. Mark the fault by ear or choose **Analysis → Run Analysis → Recording Quality**. For a suitable clipping finding, choose **Repair Clipping…** and preview the repair.
2. For a manual repair, mark just the affected samples. Open the effect and check the target at the top. Turn on **Preview with other channels** to hear the change in context. Apply the repair, then press **Control+Shift+B** to select all channels and check the complete recording.
3. If you need a stereo mix, choose **File → Export Audio…** and select a format. Set **Channels** to **Stereo** and turn on **Assign input channels manually**. Route each microphone to **Left**, **Right**, **Both** or **Off**. Audition the mix before you export.

### Produce a timed transcript and a plain text script

For timed text, choose **Analysis → Timed Captions…**, then **Transcribe Speech**. Select a row and click **Audition Caption** to check the words against the recording. Correct the text, then use **Export Captions** to save a SubRip or WebVTT file. For bilingual subtitles, [translate and check the captions](#correct-translate-and-export-timed-captions) first.

For a plain text script, choose **Analysis → Transcribe Audio…** in a waveform. Choose **Selection** or **Entire File**, set the language and click **Transcribe**. Check the transcript and choose **Save Text…**. To turn a script back into audio, choose **Tools → Speech Converter…** and set **Conversion** to **Text to Speech**.

### Check an edit without speakers

Choose **Edit → Selection → Set Selection…**. Set **Units** to **Sample frames**, enter the start and finish and click **Apply**. Open **Compare Edit…** to inspect both edges. Check the old and new lengths and how far the later audio will move before you choose **Apply Edit**.

For a text summary, [enable Edit Status](#read-and-hear-the-current-edit) and press **Control+Shift+I**. With VoiceOver, use **Tools → Read Aloud** to check the playhead, selection length and edit target. **Analysis → Amplitude Statistics…** gives the peak, DC offset and level for each channel.

![Compare Edit with close-ups of both ends, frame changes, playback choices and a measured jump at the join.](images/edit-comparison.png)

To check a lossless copy, open **Tools → Compare Files…** and compare it with the source. Check sample rates, channel counts and frame counts before comparing samples. Files with identical samples can still have different tags or cover artwork.

### Recover a project with missing media or effects

The project keeps your edits while you look for the recordings. Locate the audio before you resume editing or saving. If a recording or the **Media** folder inside the project is a symbolic link, AUdit lists the affected recordings as missing. Locate the original files and relink them to put copies back in the project.

![A project with a missing interview recording and an unavailable effect. Locate Project Media and Unavailable plug-ins appear above the timeline.](images/project-recovery.png)

1. Choose **Locate Project Media…** beside **Missing project media**. Choose **Locate Folder…** to search a backup or **Locate File…** for a single source. For an effects rack, keep the matching **.dry.caf** file alongside the processed recording. Check each match as described under [Import Timeline](#exchange-timelines-with-other-editors).
2. Click **Relink Matched Files**. You can return to the remaining sources later. When all recordings are present, check playback and save the project to collect them.

   ![Locate Project Media with two clips that need the same recording.](images/locate-project-media.png)

3. Expand **Unavailable plug-ins** to identify the track, bus or master slot with a missing effect. Playback skips it and the project keeps its settings. Install the plug-in and click **Recheck Plug-ins** or choose **Mix → Recheck Project Plug-ins**. To export without the effect, open its chain and bypass it. Listen to the mix before exporting.

## Default keyboard shortcuts

The tables list the **Default** shortcuts and some useful commands with no assigned key. To look up any command or give it a shortcut, open **AUdit → Keyboard Shortcuts…**, select the command and choose **Add Shortcut…**. To try a key without running its command, turn on **AUdit → Shortcut Help**. Press Escape to finish.

Some functions depend on the open document, the selection or the window that has focus. While you type in a text field, the usual text editing keys apply. On some keyboards you’ll need to hold **Fn** to use the function keys.

![Keyboard Shortcuts showing assigned bindings at the right of the command list and controls for adding or editing a binding.](images/settings-shortcuts.png)

### Documents, windows and Help

To use **Show Edit Status**, [enable the readout](#read-and-hear-the-current-edit) first. Update commands appear in direct downloads configured for automatic updates.

| Command | Shortcut |
| --- | --- |
| New Sound | Command+N or Control+N |
| New Project | Command+Shift+N |
| Open… | Command+O or Control+O |
| Save | Command+S or Control+S |
| Save As… | Command+Shift+S |
| Export Audio… | Command+Shift+E |
| Close Window | Command+W or Control+F4 |
| Settings… | Command+Comma |
| Project Settings… | Command+Option+Comma |
| Import Timeline… | unassigned |
| Export Timeline… | unassigned |
| Keyboard Shortcuts… | unassigned |
| Shortcut Help | unassigned |
| Open Keyboard Practice Sound | unassigned |
| Assign Shortcut to Focused Control… | unassigned |
| Check for Updates… | unassigned |
| Automatically Check for Updates | unassigned |
| Run Command… | Command+Shift+P |
| Inspector | Command+Shift+I |
| Mixer | Command+Shift+M |
| Show Edit Status | Control+Shift+I |
| Activity | unassigned |
| Next Sound Document | Control+F6 |
| Switch Between Waveform and Control | Option+F6 |
| Bring Related Windows Forward | unassigned |
| Return to Document | Option+F8 |
| Arrange Related Windows on This Screen | unassigned |
| Focus Next Editor Area | Option+F7 |
| Focus Previous Editor Area | Shift+Option+F7 |
| Return to Starting Control | Shift+Option+F6 |
| Control Window | F11 |
| AUdit Help | F1 |
| Hide AUdit | Command+H |
| Hide Others | Command+Option+H |
| Minimise | Command+M |
| Quit AUdit | Command+Q |

### Keys in Audio Clipboards

Use the arrow keys to select a slot. Leave the name field before using letter keys.

| Action | Shortcut |
| --- | --- |
| Store Current Clipboard | S |
| Play or Stop | P |
| Loop | L |
| Recall | C |
| Paste | I |
| Mix | M |
| Replace Selection | R |
| Overwrite | O |

### Keys in Takes and Comping

Select a take with the arrow keys. Leave the frame and crossfade fields before using letter keys.

| Action | Shortcut |
| --- | --- |
| Previous Take | B |
| Next Take | N |
| Hold to Compare | H |
| Undo Passage | Z |
| Whole Take | W |
| Linked microphones | G |
| In mix | M |
| Loop | L |
| Play Take | P |
| Play Comp | C |
| Play Current | O |
| Stop | S |
| Use Passage | U |

### Shortcuts for reviewing edits

Use these keys in the waveform or project editor. The commands are in **Analysis → Staged Edits**.

| Command | Shortcut |
| --- | --- |
| Stage Cut from Selection | Shift+X |
| Stage Gain from Selection | Shift+G |
| Stage Cuts from Named Ranges | Shift+D |
| Stage Gain from Named Ranges | Shift+F |
| Review Staged Edits… | Shift+B |

### Review Staged Edits and Repair Centre

These keys work when **Review Staged Edits** or **Repair Centre** has focus. Press **S** to choose the audition scope with the arrow keys and Return. Press **I** to include or exclude the current edit. In a project, **Reopen Applied Edits** lets you revise a batch you’ve applied.

Keys **1** to **6** move the start, end or both boundaries (**Roll**) by one sample frame. A minus sign means earlier and a plus sign means later. Hold the key to move further, then release it to hear the join. [Try reviewing two edits](#review-an-interview-from-the-keyboard).

| Action | Shortcut |
| --- | --- |
| Previous | P |
| Next | N |
| Accept and Next | A |
| Bypass and Next | B |
| Include Selected Edit | I |
| Audition Scope | S |
| Play Joins | J |
| Cycle Comparison | C |
| Play Original | O |
| Play Proposed | E |
| Play Removed | R |
| Play Programme | G |
| Stop | T |
| Start −1 | 1 |
| Start +1 | 2 |
| End −1 | 3 |
| End +1 | 4 |
| Roll −1 | 5 |
| Roll +1 | 6 |
| Reset Bounds | 0 |
| Reopen Applied Edits | U |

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
| Quick Record | Command+Shift+R |
| Record New Take | Shift+F9 |
| Takes and Comping… | Command+Shift+T |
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
| Audio Clipboards… | Command+Shift+V |
| Sample Editor… | Command+Option+P |
| Change Volume… | Command+Option+G |
| Effects Rack… | Command+Option+E |
| Align Recording… | unassigned |
| Restore Speed… | unassigned |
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
| Restore Visible Controls | Command+Option+Shift+0 |
| Split at Playhead | Command+K |
| Clip Settings… | unassigned |
| Align Clip Start to Playhead | unassigned |

### Channels, markers and magnification

| Command | Shortcut |
| --- | --- |
| Select All Channels | Control+Shift+B |
| Toggle Left Channel | Control+Shift+L |
| Toggle Right Channel | Control+Shift+R |
| Add Marker at Playhead | M or Control+Q |
| Markers… | unassigned |
| Cycle Waveform Marks | Option+M |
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

To try a preset, open the effect and choose a name from **Presets**. Check the settings and any curve points, then preview the result before applying it. The menu also lists your saved presets. Where **Default** appears, it’s a named preset. Use **Reset Parameters** to restore the effect’s starting values.

![Peak Normalise with its Presets menu, peak target and independent channel option.](images/peak-normalise.png)

### Effects A to F

**Adaptive Noise Reduction** — Air conditioning · Street noise.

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

**Reconstruct Damaged Audio** — Short dropouts · Overloaded peaks.

**Reduce Centre** — Default · Full stereo · Instrumental mono · Instrumental stereo · Reduced vocals with extra stereo · Reduced vocals with more stereo · Reduced vocals with some stereo · Simple bandstop · Simple cancellation.

**Reduce Reverb** — Spoken word · Large room.

**Remove DC Offset** — Default · Remove stable offset · Remove varying offset.

**Remove Hum** — 50 Hz mains · 60 Hz mains.

**Remove Mouth Clicks** — Light clicks · Strong clicks.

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

[Ashley Cox](https://ashleycox.co.uk) develops AUdit. The editor is free and will remain free.

If you’d like to support development, [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE) or choose **Help → Donate to AUdit**. Both open PayPal in your browser. You can use the menu command even when no document is open.

To assign a shortcut, open **AUdit → Keyboard Shortcuts…**, search for **Donate to AUdit**, select the command and choose **Add Shortcut…**.

![The Donate to AUdit command selected in Keyboard Shortcuts.](images/donate-shortcut.png)
