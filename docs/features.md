# AUdit features

Edit one sound in the waveform editor or arrange and mix clips on a timeline. Use the pointer, the keyboard or VoiceOver. [AUdit manual](manual.md)

## Waveform editing

- Open a sound from disk or an HTTPS link, or start with an empty waveform. Edit mono, stereo and multichannel audio. Choose which channels to edit or export.
- Drag either end of a selection, set it as the sound plays, or enter an exact time or sample frame. Zoom in on either end, move it in small or large steps, or snap it to a zero crossing.
- Drop markers as you listen. Find, move or rename them. Select the audio between two markers. Add markers where sound starts after silence. Save named ranges and play, loop or export them later.
- Cut, copy, paste or mix audio from the clipboard. Use it to replace audio or make a crossfade. Paste at either end of a selection, at the start or end of the sound, or into a new file.
- Trim to a selection, save it as a new file or fill it with silence, tone or noise. Close the gap after a cut or leave silence to keep later audio in time.
- Hear a cut before you make it. Compare a straight cut, a gap and a short crossfade. Check the length, levels and any sharp change in sound at the join.
- Find an earlier edit in Undo History. Compare both versions on the same time scale, listen to them and restore the one you want.

[Waveform navigation](manual.md#navigate-the-waveform) · [Selections and named ranges](manual.md#mark-recall-and-measure-a-selection) · [Edit history](manual.md#browse-and-restore-edit-history)

## Transport and display

- Set separate rewind and fast-forward speeds. Play at half speed in either direction. Stop and return to where you started. While paused, set the wind keys to move while you hold them, jump a set distance or keep winding after a press.
- Move by a set step, a page, the visible range or a time you type. Jump to the file ends or the selection brackets. Find the next point where the sound reaches a level you choose.
- Hear the sound on either side of the playhead or a bracket, or around the join of a cut. Set three playback commands to different ranges and loop counts. Play an intro, loop a selection and play the ending.
- Draw a separate range for a preview. Change the playback speed or channels during the preview and keep its end point and loop count.
- Pan and zoom with the pointer or the overview. See the whole sound, a range or one sample. Make the waveform taller or return to the last view. Stack or overlay channels. Use time or sample-frame rulers and peak or RMS meters with peak hold.
- Use the spectrogram to check the level at a given time and frequency. Draw a band or type its bounds. Hear the original, the result or the sound removed from that band.
- Set a separate listening volume and balance. Listen in stereo, in mono or with either side in both ears. Cancel a waveform edit while it runs.

[Transport and playback ranges](manual.md#transport-and-playback-ranges) · [Waveform layout](manual.md#arrange-the-waveform-window) · [Spectrogram](manual.md#inspect-frequencies-in-a-waveform)

## Multitrack editing and mixing

- Start a project or add tracks to an open sound. Drop audio from Finder, or import it to a new track or an existing one. Group mono and stereo tracks in folders.
- Save a template with the project’s sample rate, track order, folders, inputs, levels and effects. Start a new project with that setup and empty tracks.
- Search and sort clips and markers by name, track or folder. Jump to the start of a clip or to a marker. When ruler scrubbing is on, hear the audio as you drag along the ruler. Pick the tracks you want to edit and keep the marked time.
- Split clips at the playhead, drag them between tracks and snap their edges to nearby clips or markers. Drag the trim handles to cut or reveal audio. Set fades with handles, or enter exact values for gain, position, trim and fades. Hear a crossfade in the mix before you apply it.
- Copy a passage to a project at the same sample rate. Its clips, fades and gaps come with it. Preview or cut a passage on selected tracks or the whole project. Move a passage to a new track and choose whether to close the gap it left.
- Set each track’s level, pan it left or right, or make it sound closer or farther away. Mute, solo, arm for recording or lock tracks against edits. Check track and master peak meters. Set the level and effects for the whole mix.
- Split the left and right channels into separate mono or stereo tracks. Convert a track between mono and stereo. Combine tracks into a mix and restore the originals with their settings, even after saving and reopening the project.

[Clip editing and mixing](manual.md#edit-clips-and-mix-a-project) · [Track arrangement](manual.md#arrange-multiple-tracks) · [Project templates](manual.md#start-with-a-sound-or-project-template)

## Recording and monitoring

- Record system audio, sound from one or more apps, and inputs from one or more audio interfaces on separate tracks at the same time. Record at the playhead, replace a selection or record a new track while the other tracks play. Use Record Dictation to punch in at the point you hear.
- Record from more than one interface with clock drift correction. AUdit looks for a sample rate the devices share. Set a timing offset for each device and rate. Use a count-in or listen to the audio before the start of the take.
- Hear hardware inputs through track and master effects while AUdit records the dry inputs. Choose separate output devices and channel pairs for playback and live input. Test each side and see the delay the device reports.
- Save input presets for Quick Recording. Start, pause or stop a take from the app, the Dock or the Mac menu bar. Add markers and open the last take.
- Watch input levels, warnings and live captions. In Recording History, play the audio around a warning or the passage a caption covers.
- Find, play and archive recoverable recordings. Restore an input to a new or existing track. Set folders for recordings and temp files, a free space limit and how long to keep old recordings.

[Multitrack recording](manual.md#set-up-a-multitrack-recording) · [Quick Recording](manual.md#start-a-quick-recording) · [Devices and recovery](manual.md#audio-devices-recording-defaults-and-recovery)

## Effects and plug-ins

- Switch between the original and the result at the same point. Match their loudness and hear the edit on its own or in the mix. Check its length, peak, RMS and loudness.
- Change gain, normalise to a set level or draw a volume curve. Use fades, pan or a dynamics curve. Use a gate, a limiter or a compressor across the whole signal or by band. See how much the effect changes the levels.
- Use high-pass, low-pass, bandpass and bandstop filters. Set a graphic or parametric EQ and see how it changes each band. Draw a filter curve or set keyframes to change the curve over time.
- Reduce noise with a noise sample, a spectrum or a drawn curve. Hear the noise the filter takes out. Repair clicks, fill small gaps, remove DC offset and trim silence.
- Add echo, reverb, flanging, Doppler or other modulation. Change pitch, tempo or sample rate. Reverse audio or invert its polarity. Remap channels or reduce the stereo centre. Lower a backing track under a voice or cover part of a recording with tone.
- Save presets and chains of effects. Bypass a step, hear the result and apply the chain in one edit.
- Run AUv2, AUv3 and VST3 plug-ins on a selection, a track or the master mix. Use the plug-in’s editor or labelled controls. Assign keys to VST3 parameters or read text from a plug-in display. Hear effect tails at the end of playback or export.

[Effect previews](manual.md#apply-and-compare-effects) · [Built-in effects](manual.md#processing-effects) · [Effect chains and plug-ins](manual.md#chain-built-in-effects-and-plug-ins) · [Factory presets](manual.md#factory-effect-preset-index)

## Audio analysis, captions and repair

- Find speech, room tone and sounds like coughs across a waveform or project. Search for words, topics and repeated takes. Match a selected sound or a reference file. Transcribe individual tracks and find where speakers change.
- See results on the waveform, timeline or in the Analysis window. Hear the passage in context or focus on its speech. Move a bracket to a result, mark it or cut it. Flag results for review or mark them as kept or repaired.
- Find clipping, dropouts, quiet passages, channel imbalance and changes in level. Check peak, RMS, true peak and short-term loudness. Save loudness readings as CSV.
- Use analysis results to plan cuts, replace sounds with room tone or repair clipped audio. Check for overlaps and hear each edit or the whole set. Apply the edits you want and undo them together.
- Correct captions and change their timing. Follow them as you listen or play the audio at a caption. Translate captions and export the original text, the translation or both as SubRip or WebVTT. Save the analysis to reopen with the same audio.
- With Apple Intelligence, get chapter suggestions, a description of a range or a proposed command to check and run. On macOS 27, find beats, bars, keys, sections and vocals in music. Jump to a downbeat or loop a phrase.
- Use Apple Audio Mix with a compatible spatial recording to hear speech or background sound. Hear what was removed and save speech and ambience as separate files or tracks.
- Measure tone frequency, speed error, RPM, wow and flutter from a hardware input or a project track. Use weighted or unweighted readings. Choose RMS, peak, peak-to-peak or a measurement based on IEC, DIN, CCIR, AES6, NAB or JIS. Save an HTML or CSV report.

[Find and edit passages](manual.md#find-hear-and-edit-passages-with-audio-analysis) · [Analysis window and captions](manual.md#work-through-the-analysis-window) · [Speed and wow and flutter](manual.md#set-playback-speed-and-measure-wow-and-flutter)

## Generators and file tools

- Insert silence, tone or noise, or use them to fill a selection. Add harmonics to a tone or sweep its pitch. Choose a type of noise or set your own frequency range or spectrum. Enter a number to repeat the same noise with the same settings.
- Turn typed text or a script from a text, RTF, Word, HTML or Markdown file into speech. Choose a Mac voice, set its pace and pitch, and save how it reads punctuation. Transcribe audio in a waveform and edit or save the text.
- Write a formula in Expression Evaluator to generate audio or change a selection. Use time, channel numbers or samples from another open file. Feed earlier samples back into the formula to make echoes. Save formulas for reuse.
- Convert files in a batch or run a saved set of effects and edits. Set rules for length, channels or sample rate. Run the recipe in AUdit or Terminal. Send files from Finder with macOS Shortcuts.
- Split files by time, count or markers. Snap cuts towards silence, hear the joins and move a cut by hand. Save naming rules, retry failed files and move originals to the Trash once their pieces pass the checks.
- Join files with a marker at each join. Export numbered files from the sections between markers. Read audio CD tracks that Finder can see. Compare two files sample by sample and check peak, RMS and other readings for each channel.

[Tones](manual.md#generate-a-tone) · [Text to speech](manual.md#generate-text-to-speech) · [Batch processing](manual.md#process-a-folder-of-recordings) · [Batch splitting](manual.md#split-a-batch-of-recordings) · [File statistics](manual.md#measure-levels-and-compare-files)

## Saving, export and Finder

- Read and write WAV, AIFF, FLAC, MP3, AAC, Apple Lossless, Ogg Vorbis and Opus. Keep marker positions in long RF64 WAV files, save named markers and update disc cues in FLAC, or keep the channel order of separate mic feeds in Opus.
- Check the format, sample rate, length, channels and markers in File Information. Edit tags and cover art on supported files without re-encoding the sound. Undo back to the opened state and save to restore the original file.
- Save clips, media, routing and effects in an editable project. Relink missing clips. Reopen tracks with full sample precision after an interrupted edit.
- Export a mix, tracks or a set of ranges in more than one format at once. Start stems at the same point. Export tracks and ranges that have their audio, even when other parts of the project are missing.
- Set the sample rate, channel layout and encoding. Hear how a stereo downmix will sound or compare an AAC or MP3 encode with the source at the same point.
- Name files by format, track, marker or range. Check paths before export. Verify finished files for rate, channel count, loudness and true peak. Hear a flagged passage and return to the same point in the source.
- Share a mix, a range or a ZIP with the editable project. Find the saved file in Finder. Quick Look shows project details and a timeline thumbnail, and can play a short clip of the mix.

[Save and export](manual.md#save-and-export) · [Export and verification](manual.md#export-one-or-more-formats) · [Finder and sharing](manual.md#share-and-work-from-finder)

## Accessibility and workspace

- Use VoiceOver to read the playhead, selection brackets, tracks, channels and levels. Use Edit Status to read or copy the last edit and the current position and selection. Read the current position once or follow the playhead.
- Choose which events to hear while you play, pause or seek. Set speech for brackets, markers and level warnings. Choose time or sample frames, the order of details and when to repeat warnings.
- Move through waveforms, clips, markers, results and charts with VoiceOver actions and rotors. Set the text size and show labels, guide lines or meter numbers.
- Assign keys to menus, commands, controls and plug-in parameters. Give one command more than one key or give the same key a different job in another window. Check for conflicts and save or share shortcut presets.
- Find and pin commands in Run Command. Search Settings, see what you changed and reset settings to their defaults. Choose which control gets focus when you open a sound.
- Pick the controls in your toolbar and save window layouts. Float the editor or transport, or show and hide controls in the main window. Use tabs, tiles or cascades. Review, save or close more than one document.
- Use macOS Shortcuts to step through analysis results or place a marker. Read the illustrated manual in Help Viewer.

[VoiceOver and shortcuts](manual.md#use-voiceover-and-customise-shortcuts) · [Settings](manual.md#settings-reference) · [Default shortcuts](manual.md#default-keyboard-shortcuts)

## App updates

- In the direct download, check for updates from the AUdit menu. Turn on automatic checks in the same menu. [Check for updates](manual.md#check-for-updates)

## Mac requirements

AUdit needs macOS 26 or later. Music analysis needs macOS 27. Speech and translation depend on language support. Some languages need a download. Chapter suggestions and commands you type use Apple Intelligence. Spatial audio needs a compatible Mac and recording. [On-device analysis](manual.md#work-through-the-analysis-window) · [Spatial audio](manual.md#use-spatial-stems-from-a-compatible-recording)

## Support AUdit

AUdit is developed by [Ashley Cox](https://ashleycox.co.uk).

If you like AUdit and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. AUdit is and always will be free.

I also welcome [code contributions](../CONTRIBUTING.md).
