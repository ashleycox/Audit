# AUdit

<img src="docs/images/audit-icon.png" width="128" height="128" alt="AUdit app icon showing a tape reel with loose orange tape on a dark teal background">

AUdit is a native macOS audio editor. I built it because I wanted an app that offered a level of precision from the keyboard that I have yet to find in any macOS application. I was a [GoldWave](https://goldwave.com) user in my Windows days, and it is the benchmark against which every application I have tried since has failed.

While GoldWave Infinity can run within a web browser, I am wholeheartedly against web apps on the desktop. They're slow, bloated and don't have the level of responsiveness required for precision editing. Hence, Audit, a precision editor designed for everything from a quick edit in one file to a large multitrack project.

[Download the latest release](https://github.com/ashleycox/Audit/releases/latest/download/AUdit.zip) · [Manual](docs/manual.md) · [Full feature list](docs/features.md)

![The waveform editor shows a stereo sound, a marked range, playback controls and channel levels.](docs/images/editor-overview.png)

## Features

### Waveform editing

- Edit mono, stereo and multichannel files. Choose the channels for an edit or to export.
- Drag either end of a selection, mark it as the sound plays, or enter the time or sample frame. Move an end in small or large steps, or snap it to a zero crossing. Single keyboard commands set selection boundaries instantly.
- View and play both ends of a selection in close-up. Preview a proposed cut, gap or short crossfade.
- Measure a cut before making it. Check its length, peak, RMS and loudness. AUdit flags possible abrupt joins.
- Set, rename, move or delete markers. Add markers where sound starts after silence. Quickly select between two markers.
- Save, search, play, loop and export named ranges. Ranges can overlap. Recall a saved or previous selection.
- Cut, paste, mix or overwrite with audio on the clipboard. Paste at either end of a selection, at the start or end of the file, or into a new file. Crossfade with the copied audio.
- Close the gap automatically after a cut or leave silence to keep later audio in place or tracks in sync. Keep marker names when pasting or changing the length across all channels.
- Trim to a selection, write it to a new file or fill it with silence, tone or noise.
- Hear an earlier edit in Undo History, compare it with the current sound and restore the version you want.

### Playback and display

- Set separate rewind and fast-forward speeds. Play at half speed in either direction. Stop and return to where playback began. Rewind and fast-forward via the keyboard, with hold and release support for precision movements when audio is paused.
- Seek by zoom leve, a set step or a page. Jump by a fixed time from 0.1 seconds to an hour, or go to an exact frame. Find the next spot where sound reaches a level you choose.
- Hear the audio before or after the playhead, before either end of a selection, or around a proposed cut. Set how much to hear on each side of the cut.
- Set three playback commands to different ranges and loop counts. Play an intro, loop a selection and play the ending. Keep one range for edits and another for playback.
- Change waveform playback speed from 0.125× to 16×. Change speed or channels during a preview and keep its end point and loop pass.
- Pan and zoom with the pointer or the overview. Zoom to a single sample, make the waveform taller or go back to the last view. Drag past the edge to scroll a selection.
- Stack or overlay channels. Use time or sample-frame rulers and peak or RMS meters with peak hold.
- Read time, frequency and level in a spectrogram for one channel. Draw or enter the bounds of a band to turn down. Hear the original, the result or the sound removed.

### Multitrack editing and mixing

- Add tracks to an open sound or start a new project. Drag and drop audio from Finder, replace a track’s audio, and group mono and stereo tracks in nested folders.
- Split a clip at the playhead. Drag clips along the timeline or onto another track. Snap their edges to markers, other clips, the playhead or either end of the selection.
- Drag a clip’s edges to trim it or bring back audio from the source. Drag the fade handles to set how long it fades in or out. Enter exact values for gain, position, trim and fades in Clip Settings.
- Hear a crossfade between two clips with the rest of the mix before applying it.
- Copy a passage from one or more tracks to another project at the same sample rate. The clips, fades and gaps come with it.
- Search for clips and markers by name, track or folder. Sort the results and jump to the start of a clip or to a marker.
- Turn on ruler scrubbing to hear the audio as you drag along the ruler. On any track, check which clips are at the playhead or where the gap around it begins and ends.
- Cut a passage from selected tracks or every track. Listen to how the cut will sound in the mix first.
- Move a passage to a new track. Leave the gap on the old track or shift later audio back to close it.
- Set each track’s level, pan it left or right, or make it sound closer or farther away. Mute or solo tracks, choose which ones record, and lock tracks against edits.
- Check peak meters for each track and the whole mix. Set the master level and effects.
- Put the left and right channels of a stereo track on separate mono or stereo tracks. Convert a track from stereo to mono or mono to stereo.
- Combine tracks into one. Get the original tracks and their settings back even after you save and reopen the project.
- Save a template with the project’s sample rate, track order, folders, inputs, levels and effects. Start a new project with that setup and empty tracks.

![A project with keys and bass clips on two tracks.](docs/images/timeline.png)

### Recording and monitoring

- Capture system audio, audio from one or more apps, and audio from one or more audio interfaces in the same take. Record each source to its own track. Combine the tracks into one or export a mixed file after recording.
- Record at the playhead, replace a selection or punch in while listening. Record a new track while the other tracks play.
- Combine multiple interfaces with clock drift correction. Set a timing offset for each device and sample rate.
- Check input levels before recording. Hear mics and other hardware through track and master effects while AUdit records the dry inputs. Adjust live plug-in settings and keep them for playback.
- Choose separate output devices for playback and live input monitoring. Pick a left and right channel for each, test each side and see how much delay the device reports.
- Set a count-in or hear the audio before the record point. Watch the countdown or hear it with VoiceOver.
- Start a Quick Recording from AUdit, the Dock or the Mac menu bar. Save input, channel and sample rate presets. Pause, add markers and open the latest take.
- See input levels, warnings and live captions as you record. In Recording History, play the audio around a warning or hear the passage a caption covers.
- Find, play and archive recoverable recordings. Restore the original input on a new or existing track. Set folders for recordings and temp files, a free space limit and how long to keep old recordings.

### Effects and plug-ins

- Switch between the source and the result at the same point. Match loudness, loop the preview or compare length, peak, RMS and loudness. Hear the selected audio on its own or in the mix.
- Change gain, normalise as a group or by channel, and set targets for peak, RMS or loudness. Use Auto Gain, draw a volume curve or match stereo levels with MaxMatch.
- Use high-pass, low-pass, bandpass and bandstop filters. Set a 7- or 10-band graphic EQ or up to 40 bands of parametric EQ. Draw curves, set keyframes and inspect the change in each band.
- Compress by peak or RMS. Use soft knees, parallel or multiband compression, expansion, limiting and gates. Fade, pan, remap channels, adjust the stereo centre, reverse audio or invert its polarity.
- Reduce noise with a copied noise sample, a spectrum or a drawn curve. Hear the noise removed. Repair clicks, fill small gaps, remove DC offset or trim silence.
- Add echo, reverb, flanging, Doppler or other modulation. Sync delay to a tempo and set the effect level and tail. Change pitch or tempo, stretch time, change playback rate or resample.
- Lower a backing track under a voice. Cover part of a recording with tone, noise or copied audio.
- Save presets and effect chains with steps you can bypass. Preview a chain and apply it in one edit.
- Run AUv2, AUv3 and VST3 plug-ins on a selection, a track or the master mix. Apply a track insert to the left or right channel of a stereo track.
- Scan extra VST3 folders. Open a plug-in’s own editor or use labelled controls. Assign keys to VST3 controls or read text from a plug-in display.
- Keep the settings for missing plug-ins and skip them during playback. Hear effect tails at the end of playback or an export of the full mix.

### Audio analysis, captions and repair

- Find words, repeated takes, speech, room tone and sounds such as coughs. Search for sounds that match an excerpt or a reference file.
- See results on the waveform or timeline. Hear the audio around a result, keep it for review, set the selection to its bounds or mark several results at once.
- Check peak, RMS, true peak and short-term loudness. Find clipping, dropouts, quiet passages, channel imbalance and changes in level. Go to the loudest passage or find where a fade starts and ends. Save loudness readings as CSV.
- Use analysis results to plan cuts, replace sounds with room tone or repair clipped audio. Check for overlaps and hear the edits one at a time or together. Apply the edits you want. One undo reverses the whole set.
- Transcribe a mix or chosen tracks. Correct words and timing or choose alternate wording. Translate captions and export SubRip or WebVTT with the original text, the translation or both.
- Find beats, bars, tempo, keys, sections and vocal entries on macOS 27. Jump to a downbeat, select four bars or loop a phrase.
- With Apple Intelligence, get suggested chapters or a proposed editing command to check and run. With compatible spatial audio, compare Apple Audio Mix settings or export separate speech and ambience.
- Measure speed, RPM, wow and flutter from a hardware input or project track. Use weighted or unweighted readings and save the report as HTML or CSV.

### Generators and file tools

- Generate silence, tones and noise, or use them to fill a selection. Add harmonics to a tone or sweep its pitch.
- Generate white, pink, brown, blue or violet noise. Set your own frequency range or spectrum. Enter a number to repeat the same noise with the same settings.
- Use the text-to-speech generator to turn typed text or a script from a text, RTF, Word, HTML or Markdown file into speech. Pick a Mac voice, set its pace and pitch, and choose how punctuation is read.
- Transcribe a waveform to plain text. Edit, copy or save the transcript.
- Write a formula in Expression Evaluator to generate audio or change a selection. Use time, channel numbers or samples from a selection in another open file. Feed earlier samples back into the formula to make echoes. Save your formulas for reuse.
- Run batch conversions, effects and edits with rules for duration, channels and sample rate. Save recipes for AUdit or Terminal, or send files from Finder with macOS Shortcuts.
- Split files by time, count or markers. Snap cuts towards silence. Check the number and size of the parts, hear and move cuts, save naming rules and retry failed files. Move originals to the Trash once their pieces pass the checks.
- Join files with a marker at each join, export sections between markers or read audio CD tracks that Finder can see.
- Compare decoded samples in two files. Check the first or largest difference, or read the peak, RMS, bias and full-scale sample count for a channel.

### Saving, export and Finder

- Open files from disk or an HTTPS link. Read and write WAV, AIFF, FLAC, MP3, AAC, Apple Lossless, Ogg Vorbis and Opus.
- Keep long marker positions in RF64 WAV, named markers and supported disc cues in FLAC, and the channel order of separate mic feeds in Opus.
- Check a file’s codec, sample format, rate and channels. Save with the source format and settings where the codec supports it.
- Edit tags and front cover art on supported files without re-encoding the sound. Undo to the opened state and save to restore the original file.
- Save editable `.auditproject` packages with clips, media, routing and effects. Relink missing audio and recover full-precision samples from an interrupted edit.
- Export a waveform, a mix, selected tracks or stems to several formats. Use the whole file, brackets, marker intervals or named ranges. Start stems at time zero and give them a common end.
- Export tracks or ranges that have their audio even when other files in the project are missing.
- Set rates, channel layouts, bit depth, dither, compression and bitrate for an export. Preview a stereo downmix with surround or custom mic routing, or compare an AAC or MP3 encode with its source at the same point.
- Generate file and folder names from formats, tracks, markers and ranges. Review the output paths and settings or hear the delivery summary. Number, skip or stop on name conflicts.
- Verify finished files against saved requirements for rate, channel count, loudness and true peak. Play a flagged passage and go back to that spot in the source.
- Share a mix, a range or a ZIP with the editable project. Quick Look shows a timeline thumbnail, project details and an optional clip of the mix.

### Accessibility and workspace

- Read the playhead, both ends of the selection, tracks, channels and meter levels with VoiceOver. Read or copy the last edit and the current position and selection.
- Set which events AUdit speaks as you play, pause or seek. Choose time or frames, the order of details and when to repeat level or clipping warnings.
- Use VoiceOver actions and rotors for waveforms, clips, markers, findings and charts. Change text size, labels, guide lines and meter numbers.
- Bind keys to commands, menus, context menus, buttons, fields, pop-up choices, VoiceOver actions and plug-in parameters. Save and share presets. Change native bindings such as Quit, Hide and Minimise.
- Find and pin commands in Run Command. Search Settings by name or task, see what changed and reset a setting to its default.
- Set up toolbars and save window layouts. Float the editor or transport, show or hide controls, or arrange windows in tabs, tiles or cascades. Tile windows when a document opens or closes.
- Read the manual in Help Viewer or look up the keys that come with AUdit. [Manual](docs/manual.md) · [Default keyboard shortcuts](docs/manual.md#default-keyboard-shortcuts)

## Mac requirements

AUdit needs macOS 26 or later. Music analysis needs macOS 27. Speech and translation depend on language support. Spatial audio needs a compatible Mac and recording. [Feature requirements](docs/features.md#mac-requirements)

## Build from source

Open `AUdit.xcodeproj` in Xcode and run the **AUdit** scheme. [Build guide](docs/build-and-distribution.md) · [Contributing](CONTRIBUTING.md)

## Credits and licence

Audit is developed by [Ashley Cox](https://ashleycox.co.uk). AUdit itself is licensed under the GNU General Public License, version 3. [Licence](LICENSE) · [Third-party notices](Vendor/)

MP3 encoding uses LAME. [LAME project](https://lame.sourceforge.io/) · [LAME notice](Vendor/LAME/LAMENotice.txt)

## Support AUdit

If you like AUdit and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. AUdit is and always will be free.
