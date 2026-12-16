# AUdit features

Edit one sound in the waveform editor or arrange and mix clips on a timeline. Use the pointer, the keyboard or VoiceOver. [AUdit manual](manual.md)

## Waveform editing

- Open a sound from disk or an HTTPS link, or start with an empty waveform. Edit mono, stereo and multichannel audio. Choose which channels to edit or export.
- Drag either end of a selection, set it as the sound plays, or enter an exact time or sample frame. Zoom in on either end, move it in small or large steps, or snap it to a zero crossing.
- [Draw individual samples](manual.md#repair-individual-samples), enter exact values or interpolate across a click. Step through jumps in either direction, undo individual strokes and listen to the repair in context or hear just the difference.
- Read and seek SMPTE timecode, including 29.97 and 59.94 drop-frame. Step by picture frame, use broadcast start times and follow a muted reference movie.
- Drop markers as you listen. Cycle through overlapping brackets, markers and the playhead. Search, sort, reveal or audition markers and named ranges. Find sound or silence and set markers at the start of each passage.
- Cut, copy, paste or mix audio from the clipboard. Use it to replace audio or make a crossfade. Paste at either end of a selection, at the start or end of the sound, or into a new file.
- Search, sort and preview nine persistent [audio clipboards](manual.md#save-a-sound-in-a-clipboard-slot). Check the active slot in either editor. Paste a multitrack selection as separate clips or mix it onto a new track.
- Trim to a selection, save it as a new file or fill it with silence, tone or noise. Close the gap after a cut or leave silence to keep later audio in time.
- Set snap tolerances and priority, the fade length and curve for each tool, and what stays selected after each kind of edit.
- Compare a cut, gap or short crossfade with the original. Hear each side separately. Step between suspect joins, check the jump in level and undo individual frame adjustments.
- Compare versions in Undo History with linked playheads and a summary of changes. Restore an edit or open the selected version as a separate document.
- Optionally [resume a waveform session](manual.md#resume-a-waveform-session) with the same playhead, view, selection, channel choice, staged edits and undo history. Review the space used by each session and remove individual histories without losing rack originals.

[Waveform navigation](manual.md#navigate-the-waveform) · [Selections and named ranges](manual.md#mark-recall-and-measure-a-selection) · [Edit history](manual.md#browse-and-restore-edit-history)

## Transport and display

- Check which tracks or channels a cut will move, what will stay in place and how long the result will be.
- Hide the transport buttons and keep the playhead, selection times and levels in view. Mark a passage to play it or preview a cut.
- Read or hear the selection length in compact windows. Set separate rewind and fast-forward speeds. Play at half speed in either direction. Stop and return to where you started. While paused, set the wind keys to move while you hold them, jump a set distance or keep winding after a press.
- Set boundaries in samples, seconds or clock time. Enter relative offsets or use programme timecode. Changing the display keeps the exact sample positions.
- Keep listening as you cut, paste, undo and redo. Waveform playback follows the audio through an edit. Project playback follows the mix timeline.
- Move by a set step, a page, the visible range or a time you type. Jump to the file ends or the selection brackets. Find the next point where the sound reaches a level you choose.
- Hear the sound on either side of the playhead or a bracket, or around the join of a cut. Set three playback commands to different ranges and loop counts. Play an intro, loop a selection and play the ending.
- Draw a separate range for a preview. Change the playback speed or channels during the preview and keep its end point and loop count. Preserve speech pitch between half and double speed in a waveform.
- Pan or scrub, silently or with snippets or variable-speed playback. Specify zoom by duration or frames per pixel. Restore a view and its amplitude scale together. Stack or overlay channels. Compare source and project time on two rulers.
- Choose the spectrogram’s resolution, frequency scale and palette. Drag or type the four edges of a band. Listen to the band or the remainder, then compare a repair. Follow a drifting tone, attenuate harmonics or reconstruct them from nearby audio.
- Set a separate listening volume and balance. Listen in stereo, in mono or with either side in both ears. Check the current device and the output pair for the next playback. Each project can use its own listening mode. Cancel a waveform edit while it runs.

[Transport and playback ranges](manual.md#transport-and-playback-ranges) · [Waveform layout](manual.md#arrange-the-waveform-window) · [Spectrogram](manual.md#inspect-frequencies-in-a-waveform)

## Multitrack editing and mixing
- [Save settings with a project](manual.md#change-settings-for-one-project). Compare project settings with application and factory defaults. Pin a value beside its control or unpin it to follow AUdit Settings. Copy selected sections from another project or exchange settings files. Save delivery requirements, effect presets and individual encoder choices with the project. Reset a single encoder option or a whole format and undo the reset. Unchanged settings follow the app’s preferences. Locate recording, export and scratch folders separately on each Mac. Keyboard shortcuts are shared.
- [Record and compare takes](manual.md#record-takes-and-assemble-a-performance) over the same phrase. See which passages are in the comp, audition the joins and undo a choice across linked microphones.

- Start a project or add tracks to an open sound in the same window. Undo the first track edit to return to the waveform. Drop audio from Finder, or import it to a new track or an existing one. Group mono and stereo tracks in folders.
- Save a project setup as a template with optional track colours, settings and a named analysis recipe. Choose defaults for new tracks, fades, clip overlaps and linked moves.
- Locate offscreen clips in the project overview. Check hidden recording destinations and edit targets in Track Status.
- [Inspect a track or clip](manual.md#find-your-place-and-keep-an-inspector-open) beside the timeline or in its own window. Pin an item, change routing, edit fades or update several tracks together.
- Search and sort clips and markers by name, track or folder. Jump to the start of a clip or to a marker. When ruler scrubbing is on, hear the audio as you drag along the ruler. [Choose which tracks to edit](manual.md#arrange-multiple-tracks) with checkboxes or keyboard commands. Browse the track list and focus a lane without changing the edit target or the marked time.
- Split clips at the playhead, drag them between tracks and snap their edges to nearby clips or markers. Preview gaps, overlaps and linked moves before dropping a clip. Trim or reveal source audio with handles. Set fades with handles, or enter exact values for gain, position, trim and fades. Hear a crossfade in the mix before you apply it.
- Copy a passage to a project at the same sample rate. Its clips, fades and gaps come with it. Preview or cut a passage on selected tracks or the whole project. Move a passage to a new track and choose whether to close the gap it left.
- Draw and move gain, pan, insert blend and send points under each waveform, or enter exact frames and values. Navigate and read points by ear, duck under marked passages and route tracks to group buses and shared effects returns.
- Set each track’s level, pan it left or right, or make it sound closer or farther away. Mute, solo, arm for recording or lock tracks against edits. Browse the mixer without changing the timeline selection. Select a strip in the timeline to bring its track into view and return to that lane with the keyboard. Adjust faders and gain fields even at the smallest mixer size. Keep the master in view and expand individual strips for routing, sends and inserts. Use the VoiceOver rotor to find a mixer button or field by channel name, or by track number for tracks with the same name. Adjust gain and pan in tenths from the Actions menu. Reset a held peak on one channel or track without clearing the others. Set the level and effects for the whole mix.
- Split the left and right channels into separate mono or stereo tracks while keeping their bus and send routing. Convert a track between mono and stereo. Combine tracks into a mix and restore the originals with their settings, even after saving and reopening the project.

[Clip editing and mixing](manual.md#edit-clips-and-mix-a-project) · [Track arrangement](manual.md#arrange-multiple-tracks) · [Project templates](manual.md#start-with-a-sound-or-project-template)

## Recording and monitoring

- Record system audio, sound from one or more apps, and inputs from one or more audio interfaces on separate tracks at the same time. Record at the playhead, replace a selection or record a new track while the other tracks play. Use Record Dictation to punch in at the point you hear.
- Record across interfaces with clock drift correction. If the input clock skips or repeats audio, AUdit stops the take and keeps the audio up to the break. Map project inputs and outputs to equipment on each Mac. Measure loopback delay and add a project offset. Use a count-in or listen to the lead-in.
- Hear hardware inputs through track and master effects while AUdit records the dry inputs. Choose separate output devices and channel pairs for playback and live input. Test each side and see the delay the device reports. Monitor one side through a VST3 effect with the other side kept in sync.
- Set sample peak, true peak, RMS or momentary loudness meters separately for source audio, recording inputs, tracks and the master. Read current and held levels in absolute or relative units. Clear held peaks on Stop while keeping overload warnings until you reset them. The recording meter and VoiceOver distinguish a cleared hold from measured silence.
- Schedule Quick Recording, trigger it from the chosen input level or start writing manually. Keep up to ten preceding seconds and set a duration limit.
- Start a new recording with Command+Shift+R, from the Dock or from the menu bar. Use the Mac’s sound input or save an input, channels, sample rate and optional trigger as a preset.
- Press F9 to [record straight into an empty project](manual.md#record-the-first-track). Choose inputs and channels, check levels and arm tracks in one sheet. Set up a missing input from the mixer, a track header or Track Status. See [which tracks will record](manual.md#check-which-tracks-will-record), which will be skipped and how much recording time remains.
- Compare elapsed and written time. Check each stretch of recording between pauses for quiet inputs and dropouts. Audition an overload, dropout or caption on the recorded channel, even after an interruption.
- Name take folders by track, date or counter. Split long takes by time or size. Restore recorded inputs to new or existing tracks and verify archive copies.
- Set the waveform cache budget and separate retention limits for sessions, recording history, captions and archived takes. Keep optional history out of a project’s take folders.

[Multitrack recording](manual.md#set-up-a-multitrack-recording) · [Quick Recording](manual.md#start-a-quick-recording) · [Devices and recovery](manual.md#audio-devices-recording-defaults-and-recovery)

## Effects and plug-ins
- [Keep effects editable](manual.md#keep-effects-editable) on a waveform or clip. Set each step’s channels independently of its ranges. Reorder, bypass, freeze or render the rack.
- Identify a local rack, rebuild it from its original recording or make a rendered copy for sharing.

- Switch between original and processed audio at the same point in an effect, rack or chain. Compare duration, peak, RMS and loudness before level matching. Match listening levels by loudness, RMS or sample peak.
- Change gain, normalise to a set level or draw a volume curve. Use fades, pan or a dynamics curve. Use a gate, a limiter or a compressor across the whole signal or by band. See how much the effect changes the levels.
- Use high-pass, low-pass, bandpass and bandstop filters. Set a graphic or parametric EQ and see how it changes each band. Draw a filter curve or set keyframes to change the curve over time. Type or reset the position and level of individual points.
- Reduce noise with a noise sample, a spectrum or a drawn curve. Hear the noise the filter takes out. Repair clicks, fill small gaps, remove DC offset and trim silence.
- Add echo, reverb, flanging, Doppler or other modulation. Change pitch, tempo or sample rate. Reverse audio or invert its polarity. Remap channels or reduce the stereo centre. Lower a backing track under a voice or cover part of a recording with tone.
- Assign a key to a command macro. Select or exclude named ranges, run built-in effect chains and edits in one undo step or send cuts and gain changes to review.
- Save or remove a complete effect chain or a preset for one step in a rack or chain. Load effect presets into batch steps too. Reset individual values or a whole effect. Bypass a step, hear the result and apply the chain in one edit. Projects keep a copy of the presets and chains they use, including the settings for each step.
- Run AUv2, AUv3 and VST3 plug-ins on a selection, a track or the master mix. Use the plug-in’s editor or labelled controls. Type a value or restore the setting a parameter had when you opened the window. Assign keys to VST3 parameters or read text from a plug-in display. Hear effect tails at the end of playback or export.

- Check installed versions, retry a failed plug-in or exclude it on this Mac. Projects retain the settings of missing inserts.

[Effect previews](manual.md#apply-and-compare-effects) · [Built-in effects](manual.md#processing-effects) · [Effect chains and plug-ins](manual.md#chain-built-in-effects-and-plug-ins) · [Factory presets](manual.md#factory-effect-preset-index)

## Audio analysis, captions and repair
- [Align recordings](manual.md#align-two-recordings-of-the-same-performance) of the same performance, check weak matches and polarity, and review any audio that would be trimmed when correcting drift.
- [Correct changes in tape or turntable speed](manual.md#correct-a-transfer-that-changes-speed) using a reference tone or manual speed points. Loop a passage, undo individual corrections and keep hand edits when measuring again.
- [Restore damaged recordings](manual.md#clean-up-a-recording-with-effects-restoration) with adaptive noise reduction, harmonic hum removal, reverb and mouth-click reduction and reconstruction of short gaps and clipped peaks. Audition the changes separately.

- Find speech, room tone and sounds like coughs across a waveform or project. Search for words, topics and repeated takes. Type the next topic while the current search runs. Match a selected sound or a reference file. Transcribe individual tracks and find where speakers change.
- See findings on the waveform, timeline or in the Analysis window. Hear them in context, move a bracket, add a marker or cut the passage. Accept, skip, dismiss or revisit findings and undo a review decision.
- Save named analysis recipes with checks, thresholds, source processing, channel choice, order and loudness targets. Check which recording and revision a result describes, return to unchanged audio or repeat a check on a marked range.
- Find clipping, dropouts, quiet passages, channel imbalance and changes in level. Check peak, RMS, true peak and short-term loudness. Match levels using all samples or a −44 dBFS gate. Save loudness readings as CSV.
- Stage cuts and gain changes from brackets or named ranges. Use the default keys to step through edits, compare versions and accept or bypass each change. Link microphone tracks, bypass rows, nudge a boundary by one frame and hear only the joins or the removed signal through the selected tracks’ buses. Keep a waveform editable on a project track, roll or crossfade a join and reopen compatible batches to change an earlier decision. Keep named takes and optionally reopen the last 50 project edits with their timecode settings.
- Find individual clicks and clipped peaks in Repair Centre. Compare each repair by ear before accepting it.
- Add room tone and clipping repairs from findings. Check original and proposed positions and the total length, resolve overlaps or stale decisions, and apply or undo the group together.
- Select words in a continuous transcript to mark their audio, or mark audio to find the words. Move spoken passages with their microphone tracks, gaps and overlaps. Compare repeated takes at matched levels, correct spelling independently and stage cuts or gain changes.
- Select a caption or word to mark its audio. Correct wording and timing separately. Translate captions and export the original, translation or both as SubRip or WebVTT, with optional speaker names.
- Check subtitle length, reading speed, gaps, overlaps and frame boundaries against project settings. Locate each issue or keep the original timing on export.
- With Apple Intelligence, get chapter suggestions, a description of a range or a proposed command to check and run. On macOS 27, find beats, bars, keys, sections and vocals in music. Jump to a downbeat or loop a phrase.
- Use Apple Audio Mix with a compatible spatial recording to hear speech or background sound. Set the mix strength by percentage, hear what was removed and save speech and ambience as separate files or tracks.
- Measure tone frequency, speed error, RPM, wow and flutter from a hardware input or a project track. Use weighted or unweighted readings. Choose RMS, peak, peak-to-peak or a measurement based on IEC, DIN, CCIR, AES6, NAB or JIS. Save an HTML or CSV report.

[Review edits by ear](manual.md#review-edits-by-ear) · [Find and edit passages](manual.md#find-hear-and-edit-passages-with-audio-analysis) · [Analysis window and captions](manual.md#work-through-the-analysis-window) · [Speed and wow and flutter](manual.md#set-playback-speed-and-measure-wow-and-flutter)

## Generators and file tools

- Insert silence, tone or noise, or use them to fill a selection. Match the insertion length to the marked range. Preview a tone or noise before inserting it or compare it with the original selection. Add harmonics to a tone, sweep its pitch or offset the phase between channels. Choose a type of noise or set your own frequency range or spectrum. Enter a number to repeat the same noise with the same settings.
- Save named presets for tones, noise, pauses and speech. Reuse voice and punctuation settings with different scripts.
- Turn typed text or a script from a text, RTF, Word, HTML or Markdown file into speech. Choose a language and voice, set the pace, pitch and punctuation, and preview a local replacement if the original voice is missing. Transcribe audio in a waveform and edit or save the text.
- Write a formula in Expression Evaluator to generate audio or change a selection. Check syntax as you type. Use time, channel numbers or samples from another open file. Feed earlier samples back into the formula to make echoes. Save formulas for reuse.
- Convert files in a batch or run a saved set of effects and edits. Set rules for length, channels or sample rate. Rehearse a recipe or macro on a copy. Check output names and retry failed or interrupted files. Run the recipe in AUdit or Terminal. If a file is missing, the batch reports it and continues with the other inputs. Send files from Finder with macOS Shortcuts.
- Split files by time, count or markers. Snap cuts towards silence, hear the joins and move a cut by hand. Save naming rules, retry failed files and move originals to the Trash once their pieces pass the checks.
- Assemble an album from ranges, markers, quiet gaps, CUE sheets or text labels. Check ISRCs, filenames and CD start times. Adjust track levels and compare a time-aligned reference at matched loudness.
- Measure a transfer tone and correct steady speed. Keep a separate original, master, numbered WAV files and listening copy with a measured delivery report.
- Trim compatible MP3 and AAC recordings and join passages without re-encoding. See how far each cut moves to reach a packet boundary, or keep the exact frames in a WAV file.
- Reorder files, sections or chapters, edit titles and gaps and hear each join. Check cumulative start times and output names before saving.
- Read audio CD tracks that Finder can see. Compare files sample by sample and check peak, RMS and other readings for each channel.

[Tones](manual.md#generate-a-tone) · [Text to speech](manual.md#generate-text-to-speech) · [Batch processing](manual.md#process-a-folder-of-recordings) · [Batch splitting](manual.md#split-a-batch-of-recordings) · [Album and transfer](manual.md#assemble-an-album-or-restore-a-transfer) · [File statistics](manual.md#measure-levels-and-compare-files)

## Saving, export and Finder
- [Import and export timelines](manual.md#exchange-timelines-with-other-editors) in Final Cut Pro XML, AAF and OpenTimelineIO. Review muted tracks, processing and extra audio before sending clips, rendered tracks or a mix at the chosen rate.
- Edit multi-hour PCM recordings and reuse unchanged audio when [saving a project](manual.md#save-and-inspect-files) after a trim.
- Keep the original audio file until its replacement is ready. A save or export stops if another app changes the destination file in the meantime.
- Use named markers as MP3 or M4A chapters. Reopen the chapter list and check titles and times during delivery verification.
- Read and write WAV, AIFF, FLAC, MP3, AAC, Apple Lossless, Ogg Vorbis and Opus. Keep marker positions in long RF64 WAV files, save named markers and update disc cues in FLAC, or keep the channel order of separate mic feeds in Opus.
- Check the format, sample rate, length, channels and markers in File Information. Edit tags and cover art on supported files without re-encoding the sound. Undo back to the opened state and save to restore the original file.
- Check the format and any loss of markers or editable tracks before saving. Write a separate copy without replacing the original.
- After adding tracks to a sound, [save the mix](manual.md#save-and-export) to the audio file or save a project to keep the clips, media, routing and effects editable. Search a folder for missing recordings and check their length, rate and channels before relinking. Reopen tracks with full sample precision after an interrupted edit.
- Export a sound, selection or mix as a single file. Export tracks and ranges in several formats at once. Start stems at the same point and export tracks with available audio even when other parts of the project are missing.
- Save named export setups for recurring jobs. Reuse formats, encoder settings, ranges, folder patterns, conflict handling and verification with the current project’s delivery targets.
- Set channel routing, resampling quality, precision and dither. Choose how to handle text, artwork, markers and private tags.
- Hear how a stereo downmix will sound or compare an AAC or MP3 encode with the source at the same point.
- Name outputs by format, track, marker or range. Search paths and review conversions before export. Set or remove a Broadcast WAV origin.
- Check rate, channels, speaker labels, timestamps, loudness and true peak. Hear a flagged passage, return to the source or retry only the failed outputs.
- Review the source recordings, versions and attached captions in a project. Control Finder audio previews, recent command searches and analysis history separately.
- Share a mix, a range or a ZIP with the editable project. Review the recordings, versions, settings, analysis and listening preview in an archive, or make a redacted project from the mix alone. Find the saved file in Finder. Quick Look shows project details and a timeline thumbnail, and can play a short clip of the mix.

[Save and export](manual.md#save-and-export) · [Export and verification](manual.md#export-one-or-more-formats) · [Finder and sharing](manual.md#share-and-work-from-finder)

## Workspace, keyboard shortcuts and accessibility

- [Activity](manual.md#check-a-task-or-recover-from-an-error) lists each document’s tasks and the files saved before a failure or cancellation. Retry an operation or copy a diagnostic that omits names and paths by default.
- Choose how much detail to hear after an edit. Pause routine announcements during playback and give recording warnings priority. Read or copy warnings in the editor without interrupting your work.
- Use VoiceOver to read the playhead, selection brackets, tracks, channels and levels. Use Edit Status to read or copy the last edit and the current position and selection. Read the current position once or follow the playhead.
- Choose which events to hear while you play, pause or seek. Set speech for brackets, markers and level warnings. Choose time or sample frames, the order of details and when to repeat warnings.
- Move through waveforms, clips, markers, results and charts with VoiceOver actions and rotors. Set the text size and show labels, guide lines or meter numbers.
- [Use the inspector](manual.md#use-the-inspector) to resample a sound or edit tags, marker positions and selection boundaries. Check channel levels and the effect of a cut before you make it.
- Choose where keyboard focus starts in a sound or project. Move between the editor, transport, results and inspector. Return to the starting control after closing a sheet or moving between panels.
- [Choose a new sound or a multitrack project at launch](manual.md#open-a-sound-or-a-project), go straight to either editor, open the file picker or start without a document.
- [Search settings](manual.md#change-audit-settings) and open a result with the arrow keys and Return, or choose a sidebar category. Compare settings with their defaults and undo a reset.
- Assign keys to menus, commands, controls and plug-in parameters. Set up keys for the sample graph, rack steps, export formats, captions and compressed files before opening the tools. Give one command more than one key or give the same key a different job in another window. Review changes before importing a preset or restoring Default. Filter the list by new, inherited, changed or cleared shortcuts and check which keys are already in use.
- Use Shortcut Help to find out what a key does without running the command. Hold one key and press another to check a combination. Assign a shortcut to the focused control.
- Use [Run Command](manual.md#find-commands-and-settings) to find a command, effect, plug-in, preset, setting or Help topic. Switch documents or go to a track or marker by name. Pin commands on this Mac or in a project.
- Preview waveform colours and bracket styles. Reuse window layouts across projects and customise each project’s toolbar. Restore hidden controls with one command. Float the editor or transport, or show and hide controls in the main window. Use tabs, tiles or cascades. Review, save or close more than one document.
- Bring an editor and its tools forward together or gather them on one display. Return to the document from a tool, including an Audio Unit or VST3 editor.
- Use macOS Shortcuts to step through analysis results or place a marker. Read the illustrated manual in Help Viewer.

[Commands and shortcuts](manual.md#find-commands-and-customise-shortcuts) · [Edit Status and VoiceOver](manual.md#check-the-edit-status-and-use-voiceover) · [Settings](manual.md#settings-reference) · [Default shortcuts](manual.md#default-keyboard-shortcuts)

## App updates

- In the direct download, check for updates from the AUdit menu. Turn on automatic checks in the same menu. [Check for updates](manual.md#check-for-updates)

## Mac requirements

AUdit needs macOS 26 or later. Music analysis needs macOS 27. Speech and translation depend on language support. Some languages need a download. Chapter suggestions and commands you type use Apple Intelligence. Spatial audio needs a compatible Mac and recording. [On-device analysis](manual.md#work-through-the-analysis-window) · [Spatial audio](manual.md#use-spatial-stems-from-a-compatible-recording)

## Support AUdit

AUdit is developed by [Ashley Cox](https://ashleycox.co.uk).

If you like AUdit and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. AUdit is and always will be free.

I also welcome [code contributions](../CONTRIBUTING.md).
