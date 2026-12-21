SOOTGLASS STUDIO (v0.3.73)
===========================
Generate images with the open MOSS-Image model on your own computer - with
one download, one window, and zero command line.

    unzip  ->  double-click Sootglass-Studio.bat  ->  Sootglass finds your GPU
    ->  you type a prompt

That is the whole setup story. Sootglass detects your graphics card, downloads
exactly the files it needs (engine + models, with a live time estimate from
your measured connection), and is ready to generate when the bars finish.
No Python. No environment variables. No cloud account. Nothing you type
ever leaves this computer.

____________________________________________________________________________

 WHY Sootglass
____________________________________________________________________________

Sootglass was built around one promise: image generation should be as easy as
installing an app - and as private as keeping a diary.

 * EASIEST POSSIBLE START
   One script, one folder, no dependencies. First start detects your GPU and
   offers the missing engine and model files with free-space checks, a time
   estimate, size verification and automatic backups. When the download is
   done, you are ready - there is no step three.

 * EVERY DOWNLOAD SHOWS PROGRESS - AND OBEYS YOU
   Engine files, CUDA runtimes, models, LoRAs and app updates all share one
   honest download experience: a live progress bar, a real "X of Y MB"
   read-out with an ETA from your actual measured speed, and a Cancel button
   that works within a second - even mid-download of a 500 MB package. The
   window stays responsive through the whole transfer, so nothing ever
   looks frozen while it is working.

 * A VRAM SAFETY NET THAT ACTS BEFORE IT HURTS
   Sootglass now uses the engine's component-level Auto-fit placement. The
   selected backend is preserved, while only the model components that do not
   fit are moved into available memory. For the full BF16 MOSS configuration on
   Vulkan, diffusion and the VAE stay on the GPU and only the oversized Qwen
   text encoder runs on the CPU. This is targeted component placement, not the
   old blanket CPU-offload mode. LoRAs are applied at runtime layer by layer,
   avoiding the large weight-preparation copy that used to stop a 12 GB card.
   If the engine still reports a memory error, Sootglass explains what to try
   next without silently changing the backend.

 * REAL-TIME CONTROL OF EVERY RENDER
   One engine process per image: every picture is saved to disk the moment
   it is finished, even in the middle of a batch. Watch it form in the live
   preview. PAUSE freezes the engine for real (VRAM stays allocated, nothing
   renders). SKIP abandons the current image and moves to the next. CANCEL
   keeps everything already saved.

 * YOUR SPEED, YOUR CALL
   Exact mode renders at full size and quality. The fast modes (~2x / ~4x
   / ~8x)
   render smaller with full steps and enlarge the finished image - great for
   browsing ideas before committing to an Exact render. Every render is
   benchmarked, so Sootglass can tell you how long the next batch will take
   before you press the button.

 * MEASURED, NOT GUESSED - WITH THE RIGHT MEASUREMENT
   The Benchmarks dialog records real seconds per image for every size,
   speed mode, step count AND model pair you have run - and estimates the
   combinations you have not, from a run made with the same pair. An
   estimate never borrows a number measured with a different precision, a
   different backend or a different sampler without saying so. It also
   tracks GPU power and energy: session, day and all-time totals, measured
   via nvidia-smi where available instead of guessing from a rated wattage.

 * LoRAs WITHOUT THE RITUAL
   Drop .safetensors files into models\loras (or fetch the official
   MOSS-Image LoRAs with the built-in GET LoRAs... dialog), tick them, set
   a strength. LoRAs are applied at runtime layer by layer - a little slower,
   but it avoids the big weight-prep copy that used to stop a 12 GB card.
   Downloads run in a background with live progress and a working Cancel -
   the interface never freezes while a file arrives.

 * EDIT A PICTURE, KEEP THE PERSON
   Reference editing is a third way to work, next to typing a prompt and
   starting from a picture ("init image"). In the Layout editor, pick a
   picture and press 'Use as reference': the face, identity and framing
   stay, and your prompt describes only the change - "keep her face,
   change the jacket". No strength dial and no mask are involved. A
   reference costs about three times a plain text render, so the '512 px
   draft' tick renders a smaller copy first (about 1.9x faster) when speed
   matters more than background fidelity.

 * PRECISIONS THAT SWITCH INSTANTLY - AND EVERYTHING KNOWS WHICH ONE
   Quantized (~11 GB), high-quality Q8 (~15 GB) or full 16-bit BF16
   (~28 GB): switching between installed variants is instant and shares the
   VAE, tokenizer and engine. Missing files download through the same
   dialog - models only, engine and graphics runtime untouched.
   The precision is not a secret anymore. Every picture you make is named
   for it (Sootglass_20261203_231341_020_q8_01.png), its sidecar records
   it, the Benchmarks table keeps one row per model pair instead of
   averaging a Q4 run with a BF16 one, and the time estimate only answers
   from a measurement made with the same pair. A switch made here is
   remembered: it cannot be silently undone by a second, older copy of
   Sootglass that still had the old model open.

 * PRIVATE BY DESIGN
   Prompts are never sent anywhere. Failed runs are logged locally; the
   error report is built locally and anonymised. For extra security, set a
   password code (4-16 characters): prompt history and the per-image
   metadata sidecars are then stored encrypted, the code itself is never
   written to disk, and startup asks for it before showing your history.
   Without a code, prompts stay in memory for the session only.

 * PORTABLE BY NATURE
   Copy the folder to another drive or another computer and everything moves
   with it: settings, models, outputs and even the encrypted history.

 * UPDATES WITHOUT FEAR
   Engine updates are backed up and rolled back automatically on failure;
   the two newest engine builds stay cached, and Repair files... restores a
   lost engine file without downloading. The engine panel names every build
   the same way (master-1148-58d1126), shows what actually changed in a
   release, and lets you go back to a build you already have without
   downloading anything. Every engine download also installs the small CPU
   and Vulkan fallback builds automatically, so a broken GPU driver still
   has a way to render (v0.3.52: the locked REQUIRED CUDA extra is picked
   up again, after an audit found the installer silently skipping it). The
   install dialog locks itself in place while the
   install runs. App updates verify the ZIP's SHA-256 digest
   before installing and keep your config, models and images.

____________________________________________________________________________

 HOW IT WAS MADE
____________________________________________________________________________

 Sootglass is an honest example of building with AI. The script was
 written by DeepAI Code, the coding agent behind this app - from the
 first line of the launcher to the reference-editing path in this
 release. The ideas, the direction, the testing against the real app and
 every picture it renders come from a human. The result is a tool that
 does exactly what its author wanted - and nothing it did not agree to.

____________________________________________________________________________

 QUICK START
____________________________________________________________________________

 1. Unpack the ZIP into any folder (for example E:\Sootglass\).
 2. Double-click Sootglass-Studio.bat. First-time setup detects your GPU
    and downloads the required files - when it finishes, Sootglass is ready.
 3. Type a prompt and press Generate.

 WHICH FILE IS WHICH
   Sootglass-Studio.bat   Start here. It hands over to the .vbs launcher,
                          which starts Sootglass with its console tucked away.
   Sootglass-Studio.vbs   The launcher itself - also safe to double-click.
   Sootglass-Studio.ps1   Sootglass itself. You can start it directly, but it
                          then runs in a normal console window.
   A minimized PowerShell icon may sit in the taskbar while Sootglass runs;
   that is the console, parked out of the way. It has to stay visible in that
   sense: a *hidden* console also hides Sootglass's own window (Windows
   treats a console app's windows as owned by its console), so Sootglass only
   ever minimizes it.

____________________________________________________________________________

 GOOD TO KNOW
____________________________________________________________________________

 - v0.3.73: AUDIT REPAIRS. The full audit of v0.3.71
   (audits\AUDIT-2026-12-21.md) found one release fault and a set of
   smaller ones; this release fixes them and ships the pause-state fix that
   the v0.3.71 package was missing (cancel a paused run, and the next run
   no longer started frozen). The repairs:
   - Cancel now also stops the end-of-batch finishing work (upscaling,
     sidecars, list entries) instead of only changing the status text.
   - Copying an engine update no longer gets stuck after one cancelled
     update; a failed first install removes its half-copied folder; the
     backup ZIP is written completely or not at all.
   - A failed final move of a downloaded model keeps the previous working
     file instead of deleting it first; a download with neither a checksum
     nor a known size is refused unless the caller verifies it another way
     (the Visual C++ installer checks Microsoft's signature).
   - Model files dialog: VAE and tokenizer paths are now really saved when
     you press OK; the Model Library cannot start a second download while
     one is running; a failed ledger save is reported instead of hidden.
   - Engine update dialog: the precision you actually use is checked from
     the start, the drive-space estimate uses one consistent drive root,
     and a build error can no longer leave the window and its timer behind.
   - Startup no longer calls a complete Q8/BF16 model set incomplete.
   - Smaller fixes: prompts shorter than 3 characters are redacted too (and
     the report footer says "redacted", not "omitted"), a cancelled model
     cache copy removes its partial file, the changelog retries after a
     network failure instead of staying empty for the session, the curl
     fallback quotes paths the same way as the rest of the app, a failed
     settings merge no longer overwrites the other instance's model choice,
     and a few leaked handles/timers are released.
 - v0.3.71: THE UI RELEASE. The window got a full working-over, and the
   two things you reach for first - the prompt box and the file list - are
   much better to live with:
   - PROMPT BOX: Ctrl+Up / Ctrl+Down nudges a (word:1.2) weight by 0.1
     without leaving the caret; typing 2+ letters shows a completion list
     built from your prompt history and the words already in the box
     (Tab takes the first match, Esc closes it); a token counter sits on the
     Prompt caption row ('76 tokens - near', '82 tokens - over' - CLIP
     chunks at 77, so 'over' means the prompt is split).
   - DRAG AND DROP: drop an image file onto the window and the Layout is
     armed from it (strength 0.7, the whole picture repainted in place) -
     no dialog, the prompt text is untouched.
   - RECENT BOX: it now says why it is empty instead of showing a blank box
     ('Locked', 'History is off', 'No prompts').
   - BIGGER THUMBNAILS in the Generated images list (40 -> 64 px, three
     rows), the list is taller, and the list's scrollbars/names were fixed
     to draw in the right colour.
   - PRESET DROPDOWN opens as wide as the longest preset name - a long
     name is no longer cut off inside the open list.
   - ONE-TIME HINTS: the Output preview and the Generate button explain
     themselves on the first hover only, then never again (remembered in
     settings).
   - FIXED: every themed drop-down painted blank (the owner-draw brush
     could not be created - it is built from the palette colour now); the
     Layout button no longer cuts 'direct' to 'direc'; the minimum window is
     900 px wide and the Generation log / Variations pair always fits the
     right panel; Space to pause no longer also clicks whatever button has
     the focus (it used to open the output folder) and holding Space toggles
     once per press, not at the key-repeat rate; the last Options tab is
     remembered.
 - v0.3.70: THE AUDIT REPAIR RELEASE. A full top-to-bottom audit of
   v0.3.69 (audits\AUDIT-2026-12-13.md) found three serious faults and a
   dozen smaller ones; all of them are fixed here. The three that mattered:
   - An engine update could DELETE your working CPU or Vulkan copy. If the
     download, the digest check or the backup failed before the old folder
     was moved aside, the cleanup step removed the target folder anyway -
     while the app still said the engine copy was not changed. It is now
     only removed when it was really moved aside, and restored on failure.
   - The engine-update dialog never opened from the first-run 'Download
     them now?' offer - a tooltip variable only existed in the main
     window's scope, the call threw, and the error was swallowed. The
     dialog now owns its tooltip and opens from every entry point.
   - Cancel during the model-cache copy was lost: the window said
     'Generation cancelled' and the engine started anyway, untracked.
     Cancelling is now checked after every copy step and immediately
     before the engine starts.
   Also fixed: prompts are scrubbed from the error report and the run log
   in every form (negative and pass-2 prompts, escaped quotes, short
   secrets); fast-batch timings no longer poison the benchmark file; the
   low-VRAM warning no longer shows twice and its 'do not warn again'
   acknowledgement works; a cancelled benchmark queue no longer comes back;
   the Model Library's Cancel and Close buttons no longer overlap and Close
   closes; the Visual C++ installer offer requires a valid Microsoft
   signature; library downloads without a checksum are flagged as such; the
   download ledger merges instead of replacing a partial set; settings,
   benchmarks and the energy ledger are written atomically; every ZIP is
   validated against Zip-Slip before it is extracted; model installs stage
   to a temp name, verify, then swap, and restore the old copy on failure.
 - v0.3.69: FAST BATCH - ALL IMAGES IN ONE ENGINE RUN. A batch used to
   start the engine once per image (the engine only writes the files at
   the END of a multi-image run), so every image paid the model load
   again. Options > Advanced tuning now has 'Fast batch': all images
   render in ONE engine run - the models load once and stay in memory.
   The live preview keeps streaming during the run (it comes from the
   step previews, not from the saved files), and progress shows the
   current image as before. The honest trade-offs, confirmed before the
   first fast batch: images are written when the whole batch is done,
   Skip is unavailable while it runs, and Cancel discards the whole
   batch. Two-pass layouts and 'same seed for every image' run per
   image as before.
 - v0.3.68: THE RUN LOGS NO LONGER STORE YOUR PROMPTS. The generation log
   (logs\run-*.txt) kept the exact engine command line - and that line
   contains the prompt and the negative prompt in PLAIN TEXT, on disk,
   whether or not the history code was set. The engine's own output in the
   same log was already redacted ('[prompt redacted]'), the command line
   was not. Now every prompt string is redacted there too; the technical
   parts of the line (model paths, size, steps, seed, sampler) stay for
   diagnosis. Found by the user during the password-protected-history
   review: a prompt should be unreadable outside the program, and the log
   folder is outside the program.
 - v0.3.67: THE ENGINE UPDATE DIALOG NEVER FREEZES. It used to read the
   installed engine's version (sd-cli --version) BEFORE the window was
   drawn - when that start was slow, the window was stuck for up to 30 s:
   no paint, no moving, nothing (reported 2026-12-10, 'I thought it was
   broken'). The version question now runs WHILE the window opens: the
   dialog paints instantly with 'checking installed version...', and the
   answer (the installed build, the UP TO DATE mark, the (installed)
   markers in the list, the repair offer) appears on its own a moment
   later. A probe that never answers now costs only a 'version could not
   be read' line - never a frozen desktop.
 - v0.3.66: THE RAM DISK RELEASE. Options > 'Scratch folder (RAM disk)...'
   picks where the preview's step pictures are written while a render runs
   - on a hard disk that is a seek every few steps, on a RAM disk it is
   free. The same dialog can also keep a verified COPY of the model files
   on the scratch disk: the engine then reads its ~15 GB from memory speed
   instead of the disk, which cuts roughly 6-7 s off every image. The
   files in models\ stay the source of truth - a stale copy is refreshed
   once, a missing or no-longer-fitting copy falls back to the original,
   and a failed copy never fails a render. Engine updates and model
   downloads stay in the app's own tmp folder on purpose (a 16 GB ramdisk
   once refused a 409 MB engine update). If the scratch folder does not
   exist at render time, everything falls back to the app's own tmp.

 - v0.3.65: THE TWO LINES ARE ONE AGAIN. The work had drifted into two
   copies of the folder; this release merges them. From one line comes the
   model-info cache and the PBKDF2-SHA256 envelopes (see v0.3.64 below);
   from the other two new things:
   - The main window comes back where you put it. The position is saved
     while you drag and on close, and restored at start - but only when it
     still sits on a connected screen, so a monitor that went away can
     never park the window where you cannot reach it.
   - A fresh Windows without the Microsoft Visual C++ runtime used to kill
     the engine with a bare exit code (0xC0000135). Sootglass now names the
     cause, checks for msvcp140.dll / vcruntime140.dll, and offers to
     download the official redistributable (~25 MB, direct from
     microsoft.com) and start its installer - with Windows' own permission
     prompt, nothing silent.

 - v0.3.64: NEW SAVED PROMPTS USE PBKDF2-SHA256. The v0.3.53 upgrade was
   supposed to switch the key derivation from SHA-1 to SHA-256, but the
   check that decides this used a 2-byte salt, and PBKDF2 refuses anything
   under 8 bytes - so it always failed and every envelope silently fell
   back to SHA-1. It now detects SHA-256 correctly and writes v3 envelopes.
   Everything saved before this version is v2 and still opens: nothing to
   migrate, and your existing history code keeps working.

 - v0.3.62: THE 8x FAST MODE IS BACK. It was hidden in v0.1.93 because the small
   draft was blown up by a plain resampler and looked bad. The fast modes now
   enlarge with the MoSR neural upscaler, so 8x is worth a try again:
   '~8x faster (35%) - softest' renders 464x256 and enlarges it to the full
   size. Measured: sampling 3,7 s (Exact 20,2 s), ~132 W (Exact ~196 W),
   11,5 s per image. The composition, colours and light are right - but the
   fine texture is gone (water droplets and speckles smooth out), so ~4x is
   still the best compromise. '~8x' is marked 'softest' in the dropdown.
 - v0.3.62: A SEED IS ONLY REPEATABLE INSIDE ONE SPEED MODE. The same seed and
   prompt rendered three times in ~8x gave three BYTE-IDENTICAL pngs, but the
   same seed at Exact / ~4x / ~8x gives three DIFFERENT pictures (mean pixel
   difference 55-63 of 255), because every mode renders its own canvas size and
   a different size means a different latent grid - the picture is redrawn, not
   just sharpened. So pick the mode first and explore seeds inside it; to make
   a picture you already like nicer, use VARIATIONS (it redraws that very png).
 - v0.3.62: THE WORKFLOW FOR A FAST FIND. Find a good picture in a fast mode
   (~2x / ~4x / ~8x), then pick it, press VARIATIONS and choose 'Exact' there:
   the picture is re-drawn at its FULL size (1360x768), and the fast modes'
   upscaler grain is replaced by real detail - on a portrait that looks
   clearly nicer (clean lashes, natural skin, crisper eyes). Use a strength
   of 0.20-0.30 to keep the picture, 0.45+ to have it redrawn bolder.
 - v0.3.62: 2K IS WHERE THE FAST MODES SHINE. The fast modes render a
   smaller draft and enlarge it with the neural upscaler, and the draft
   grows with the chosen resolution: at 1360x768 the ~8x draft is only
   464x256 (soft, and the upscaler invents a grainy sparkle), but at
   2K (2560x1440) the same ~8x mode drafts at 896x504 - big enough that
   the upscaled picture keeps its structure and looks clean and detailed
   (sampling 10 s, whole picture ~22 s). At 4K the ~8x draft is 1344x756,
   i.e. MORE real pixels than today's 1360x768 'Exact' picture.
   Rule of thumb: 1360x768 -> use Exact or ~2x for the final picture;
   2K/4K -> the fast modes are production quality.
 - v0.3.62: A VARIATION IS CHEAP. The 'strength' slider also decides how
   much of the work is done: at strength 0.25 the engine runs only 7 of
   the 24 steps (24 x 0.25), so a 2K re-draw takes ~22 s instead of ~75 s.
   A variation is a VAE round-trip of the source plus a partial re-draw:
   it is always calmer and smoother than the source (the VAE encoder
   smooths away the upscaler's fine grain), never more detailed.
 - v0.3.62: MODEL LIBRARY (new). 'Options > Model library...' lists every
   model the installed engine documents. The list is read from the engine's
   own catalogue at runtime, so a new engine brings its new models here
   without a new Sootglass release (64 models today, e.g. MOSS-Image,
   FLUX.1/2/3, Qwen-Image, Z-Image, Nucleus-Image, Wan, LTX2 ...).
   Pick a model to see its files with the real sizes, tick what you need
   and press Download. Nothing is fetched until you press the button, the
   size and the SHA-256 of every file are checked before it is used, and
   'Use for Sootglass' points the app at the new files.
   Two quants can have the same size (Q4_0 and Q4_K are both exactly
   4.5 bits per weight). The k-quant is the better picture, so it is
   the one marked *, and the status line says when a same-size
   variant exists - it is a different quantizer, not a copy.
   When a model has a Base and an SFT version of the same file, only
   the SFT is shown - same size, better model, so the Base twin would
   only confuse.
   The model list is searchable and sortable (name, smallest first,
   most downloads). Each entry shows the size of its picture maker
   and a mark: ✓ fits your card, ⚠ too big.
   The sizes and the download counts are read in the background from
   Hugging Face, one small request per model.
   The list itself was rebuilt from the ground up in this release. What the
   user asked for was simple: no junk, no duplicates, and every file told
   the truth about what it is. So:
   - The FOLDER inside a repository decides what a file is (transformer/ is
     the picture maker, vae/ is the decoder, text_encoder/ is the text
     reader). The file name is only a fallback - before, a 9 GB transformer
     was labelled 'the image decoder'.
   - A row that asks for one part keeps only the files of that part. A link
     to a whole repository no longer drags in a 61 GB model that does not
     belong to it.
   - Junk is gone: config json files, READMEs, licenses, .ckpt/.pth copies,
     training leftovers.
   - The many quantizations of one model are ONE line ('... (N builds)'),
     and a model that is split into pieces is ONE line ('... (N pieces)') -
     all of its pieces are downloaded together.
   - A file of another model of the same guide (the FLUX.2 dev weights must
     never be offered as the decoder of the Klein 4B) is never offered.
   - Only ONE model is ticked at a time: the Base twin of an SFT model is
     not ticked next to it.
   - Q4 is the one that is ticked (Q4_K over Q4_0 at the same size - both
     are exactly 4.5 bits per weight), not the smallest file.
   - The name on disk is unique: two files called the same thing from two
     repositories do not overwrite each other.
   - The files of a model are read from the engine's own catalogue, the
     guide of the model and the example scripts of the engine - the script
     names the exact files the model runs with. A guide that lists its
     weights in plain sentences instead of a table is read too.
   - The size and the SHA-256 of every file are taken from the server. A
     file whose hash the server does not publish is still verified: the app
     asks the server for the hash of the file it is about to send.
   - The list never blinks while the background scan runs: the rows are
     updated in place and the selection is kept.
   - The file list is read in the background too, so the window stays usable
     while Hugging Face is asked.
   - The example scripts of the engine say which file is which part, and
     the app follows them: the byT5 small glyphxl of the HunyuanVideo is
     listed as its own part (the engine needs it), the CLIP-L, the CLIP-G
     and the T5 of the Stable Diffusion 3 are three separate parts, and
     one file that the script loads for the picture maker AND the decoder
     is the whole model in one file.
   - When a model is a video model, the task of the file matters: the
     text-to-video checkpoint of the HunyuanVideo is offered, not the
     image-to-video one of the same family.
   - Every download is remembered in a ledger (config\\library-downloads.json), so a model can be
     switched to (the app points at its files without asking Hugging Face again) and
     the files of one download can be deleted exactly - nothing else is touched.
     A 'Downloaded models...' button in the library window lists the models that are
     on the disk, with a Use and a Delete option per model. The models on the disk are
     marked in the model list.
   - The model info (sizes, downloads, likes) is remembered in a cache file
     (config\model-info-cache.json). The second time the library opens, the
     models the cache already knows are shown at once and Hugging Face is
     only asked about the models it does not know yet - entries older than
     a week are refreshed once, and a new engine build (a different commit)
     rebuilds the cache.
   - A part that is only needed for a special task (the vision encoder for
     picture input, a LoRA, a ControlNet, the small decoder) is shown but
     NOT ticked - the download of 'what it needs' does not grow by 18 GB
     of extras. A model that is nothing but such a part (AnimateDiff is
     only a motion module) keeps it.
   The library is grouped by WHAT a model needs, not by file:
   'the picture maker', 'the image decoder', 'the text reader'.
   The files marked * are the ones this model needs - the right
   format for the slot, the Q4 build of the weights, and every shard
   of a split model. 'Download what it needs' grabs exactly that set.
   The list follows the INSTALLED engine (its commit is shown in the
   header), so it shows the models that engine build really knows.
 - v0.3.61: MEASURED POWER AND TIME PER MODE (RTX 3080 Ti, 1360x768, 24 steps):
   Exact    - engine renders 1360x768, sampling 20,2 s, GPU ~196 W (peak 307 W),
              ~29 s per image including the load.
   ~4x      - engine renders 672x384 and MoSR enlarges it to 1360x768; sampling
              6,9 s at ~146 W (peak 168 W), plus the upscale pass at ~116 W -
              ~15 s per image and roughly HALF the energy of Exact.
   Idle     - the GPU sits at ~41 W when nothing is rendering.
 - v0.3.61: THE STATUS LINE NOW SHOWS THE REAL NUMBERS. It used to keep the
   previous run's 'it/s' and 'avg s/image' (a one-image run showed the numbers
   of the run before it). Every timing is now tied to the run it belongs to.
 - v0.3.61: THE IMAGE LIST NO LONGER TURNS BLUE. Every new image used to add
   one more highlighted row (the list allows ctrl/shift multi-select), so after a
   few runs the whole list was blue. Now only the newest image is highlighted.
 - v0.3.61: THE VARIATIONS BUTTON MOVED. It now sits under the 'Generated images'
   list, next to 'Generation log' - with the pictures it works on. You can also
   right-click an image in the list and pick 'Make variations'.
 - v0.3.61: THE RENDER SPEED IS REMEMBERED. It always came back as 'Exact' after a
   restart, so the app did the slow, power-hungry render even when you had picked
   a faster mode. Now your choice survives a restart.
 - v0.3.61: TRY A NEW VARIATION OF A PICTURE YOU ALREADY MADE. Select an
   image in the 'Generated images' list, then click 'Variations' next to
   'Cut background'. Sootglass redraws that picture from itself: the scene
   stays in place, but the details are drawn again. A low strength keeps
   almost everything and mainly changes fine detail; a higher strength
   changes the picture more clearly while keeping its style and composition.
   The dialog asks for a strength from 0.05 to 0.95 (default 0.35), the
   number of variations (1 to 32, defaulting to the Images count), and the
   render speed: 'Exact (full quality)', '~2x faster (70%)', '~4x faster
   (50%)' or '~8x faster (35%) - softest'. The fast modes render a smaller
   draft and enlarge it with the
   neural upscaler. They use roughly half or a quarter of the GPU work and
   power, but the final details are a little softer.
   'Use the prompt of the source image' is ticked by default. If the prompt
   was not saved by the app's privacy history feature, the dialog says so
   and uses the prompt box instead.
   The strength is read as text, so a decimal point works in every locale.
   This matters here: this computer uses a comma as the decimal separator,
   and a numeric spinner silently changed 0.25 into 0.95. Every variation
   gets its own seed, even when 'same seed for every image' is switched on,
   so a variation cannot be the same file twice. The output is named
   Sootglass_<stamp>_var_<precision>_01.png (and _02, _03...); its sidecar
   records the source as VariationOf, plus VariationStrength, SpeedMode and
   the seed. The source must be a valid PNG. If its size is not a multiple
   of 16, the app snaps it down to a size the engine accepts.
   Measured live on an RTX 3080 Ti (int8 diffusion, Q8_0 LLM, 1360x768,
   24 steps, MOSS-Image): strength 0.25 in ~2x mode took 4.0 s to sample and
   12.7 s in total including the model load. Its mean pixel difference from
   the source was 10.0, with about 26-31% of pixels visibly changed, mainly
   fine detail. The same test at strength 0.95 took 19.3 s to sample and
   29.4 s in total; mean difference was 39.8. So ~2x was about 2.3x faster
   and used roughly half the GPU energy. The result kept the same apple,
   table, window and light; only the wood grain, highlights and small details
   changed.
 The 'Images' list used to hold
   1, 2, 4, 8, 16, 32, 64... - powers of two only - so 3 (or 5, or 6) could
   not be picked at all. Every count from 1 to 32 is there now, then 64, 128,
   256, 512 and 1000.
 - v0.3.60: WANT THE SAME PICTURE THREE TIMES? Now you can. Settings ->
   'Batch & seeds' -> tick 'Same seed for every image (identical copies)'.
   With 'Images' set to 3 the run then produces three IDENTICAL pictures.
   Without the tick every image of a run gets the NEXT seed (42, 43, 44...)
   and you get three different variations of the same scene.
   IMPORTANT, and the reason this is not obvious: a seed only reproduces a
   picture when the PROMPT, the SEED, the MODEL PAIR, the STEPS and the
   RENDER SIZE are all the same. The faster modes (~2x, ~4x) render a
   SMALLER picture - a different latent grid - so the same seed there gives a
   completely DIFFERENT picture, not a smaller copy of the same one. To
   compare modes, keep the mode and the resolution fixed.
   The sidecar (.json) of every image now says the seed that was REALLY
   used - with the tick on, three images say seed 42, not 42/43/44.
   Measured on this machine (int8 + Q8 LLM, 1360x768, 24 steps) with the
   current engine (master-1187):
     Exact  1360x768   20.2 s sampling   29.1 s total
     ~2x     944x528   11.6 s sampling   19.6 s total
     ~4x     672x384    6.7 s sampling   14.8 s total
     ~8x     464x256    3.7 s sampling   11.5 s total
   (the totals include the model load; the ~2x/~4x/~8x totals do NOT include
   the ~1.5 s neural enlargement, which happens after the render)
 - v0.3.59: THE FAST MODES NO LONGER LOOK BLURRY. '~2x faster' and '~4x
   faster' render a small draft and then enlarge it. The enlargement used
   to be a plain bicubic stretch, which kept only about HALF of the real
   detail - the picture looked soft. Now Sootglass enlarges the draft with
   a neural upscaler (MoSR, the 17 MB file in models\upscalers) when that
   file is there, and falls back to the built-in bicubic when it is not.
   Measured on the SAME draft: the detail in the picture nearly DOUBLED
   (gradients 11.9 -> 20.8) and the fine filigree in the armour, the edge
   of the blade and the hair strands separate instead of smearing.
   It costs about 1.5 s per picture and no extra VRAM while a render is
   running (the enlargement waits for the render to finish).
   To go back to the old behaviour, set "UpscalerModel": "none" in
   config\settings.json (or point it at any .pth upscaler file).
 - v0.3.58: the Log & error report window (Ctrl+E) is a real window now.
   It resizes (drag the edges, or maximise it), the buttons sit in a bar
   that is pinned to the bottom, so no button can be cut off again, and the
   log text WRAPS - a long engine line no longer runs off the right edge.
   The run list is a narrow strip (drag the splitter to widen it if you
   want more of it), 'Wrap lines' turns the wrapping off for wide lines,
   'A-'/'A+' change the text size, and a second tab SHOWS the anonymised
   error report instead of only copying it to the clipboard.
 - v0.3.57: everything knows which precision made an image. A deliberate
   Q8 switch can no longer be undone by a second, older copy of Sootglass
   (the model pair is merged on save instead of overwritten), the model
   files you type in by hand are applied to the settings too, and the
   settings save is serialized so two copies cannot clobber each other.
   File names carry the precision (q4 / q8 / q16), sidecars record the
   diffusion model, the LLM, the precision and the measured time, the
   Benchmarks table keeps one row per model pair, and the time estimate
   prefers a measurement from the same model pair, backend and sampler.
   Sidecars are written atomically, so a crash can no longer leave a
   half-written metadata file. The image info panel shows the wall time
   AND the sampling time. The old key-debug logger (which wrote to disk on
   every keypress) is gone.
 - v0.3.57 keyboard shortcuts: Ctrl+G or Ctrl+Enter generates, Esc or
   Ctrl+. cancels, Ctrl+P or Space pauses, Ctrl+S skips, Ctrl+O opens the
   Options menu, Ctrl+/ shows the full shortcut list. Every dialog a
   shortcut opens closes with the same key.
 - v0.3.56 independent engine-copy updates: the Engine update dialog now has
   an "UPDATE INSTALLED COPY" control. Choose CPU or Vulkan and refresh that
   side-by-side engine copy without changing the active backend, EnginePath,
   models or other settings. The downloaded package is SHA-256 verified, the
   new engine is started to confirm it works, and the previous copy is kept
   as a compressed backup or restored automatically if the update fails.
 - v0.3.55 Vulkan crash guard: the full-BF16 Vulkan path now blocks unsafe
   large exact renders before the engine starts. This prevents a Windows
   access-violation crash (0xC0000005) on a 12 GB card. The quick benchmark
   automatically omits the 2048 x 2048 case for this configuration because
   512 x 512 and 1024 x 1024 are the live-verified safe range.
 - v0.3.54 download reliability: large model and engine downloads use automatic
   parallel range transfers when the server supports them, resume cleanly after
   cancellation or a failed round, validate exact byte ranges and published
   SHA-256 digests, and retry once from scratch if an integrity check fails.
   The download window remains compact, shows a rolling speed/ETA, and its
   Cancel button keeps partial data for the next attempt.
 - v0.3.54 Auto-fit memory management: the old CPU-offload checkbox is replaced
   by Auto-fit. The engine keeps the selected backend and moves only components
   that do not fit. The full BF16 Vulkan configuration was live-verified on an
   RTX 3080 Ti: the Qwen text encoder moves to CPU, diffusion and VAE remain
   on Vulkan, and a 512x512 / 8-step image completed successfully in 34.1 s.
 - v0.3.53 backend honesty: switching the backend in Setup now really
   switches the engine binary (Vulkan/CPU variants were silently ignored and
   every 'backend' kept running the CUDA engine - a live test drew GPU-level
   power on all three). Saving a backend without its engine variant installed
   now warns instead of silently using CUDA, and choosing Vulkan/CPU with the
   CUDA-only int8 model warns immediately that it cannot load (BF16 precision
   is the cross-backend variant). Model-format load failures show an honest
   dialog instead of a cryptic engine error.
 - v0.3.53 hardening from the second audit sweep (MED/LOW): envelope v3 uses
   PBKDF2-SHA256 key derivation (legacy envelopes still open), shared safe-prompt
   gate for both windows, bounded nvidia-smi probes, one Global\ mutex so two
   launches cannot corrupt settings.json, atomic quick-mode settings saves,
   batch-end timing/raw-fields parity in the image info panel, per-drive disk
   space math for model installs, ToolTip/timer/brush disposal cleanup, and
   dead-code removal with silent-exception logging.
 - Quality defaults follow the model guidance: 50 steps, CFG 3, sizes in
   multiples of 16. JSON layout prompts use centered yxyx boxes and skip the
   style prefix.
 - v0.3.52 fixes from a full code audit: the launcher relaunch actually runs
   again (a call-before-definition bug had silently disabled it), the
   hardware-setup relaunch releases the single-instance lock so the new copy
   cannot die with 'already running', Soft keep-face restore truly mixes 15%
   engine grain instead of darkening the kept face, LoRA downloads stay
   locked inside the loras folder, and the engine-version probe can no
   longer freeze the window.
 - Very short prompts (under about 15 characters) automatically get a small
   quality block appended (detail, focus, composition) - a lazy prompt still
   inherits the treatment. Longer prompts are sent exactly as typed.
 - 17 visual styles, negative prompt, safe mode (local prompt gate, opt-out)
   and an optional exact-command-line log are all in the Generation dialog.
 - Speed & memory extras: SageAttention, EasyCache (1.3-1.6x faster), VAE
   tiling for renders above 3 MP, and advanced tuning (distilled guidance,
   tileable output, sampler RNG, max VRAM budget, eager load, prefetch).
 - Reference edits ('Use as reference' in the Layout editor) give the picture
   to the engine as a reference instead of an init image: identity and
   framing survive, no strength or mask is used, and no vision projector is
   needed. They cost roughly 3x a text-only render (measured), and the
   per-image sidecar records the reference under 'ReferenceImage'.
 - Sampler facts are verified in-house and shown on hover - including the one
   known trap: the 'ays' schedule with second-order samplers renders blank.
 - Reset all settings (Options) preserves models, outputs and history.
 - The window resizes without fighting you: the layout never moves or resizes
   the window itself (that is what used to fight your mouse and break the
   restore bounds after maximize/restore), the editor column keeps the width
   its own controls need - the Generate/Layout/Open/Cut stack can no longer
   hang out of the panel and overlap the rows under it - and a maximized
   window comes back to exactly the size you had.
 - Security software: Sootglass compiles a small C# helper only when you
   actually use the fill, cut-background or blend tools (or paint in the
   Layout editor), never at startup - so Norton, Defender, Avast or anything
   else can sit at its default setting and the app still starts.
   (The C# compiler leaves a randomly named unsigned dll in the temp folder,
   and AV software sometimes flags that as a trojan and blocks the compile -
   which used to take the Layout editor and its resize handles with it.)
   Sootglass keeps its compiler output out of %TEMP% and says exactly which
   feature is unavailable if a helper is blocked.
 - If the app ever fails to start with a parse error, the script file may
   have been truncated - restore it from the ZIP; a technical report is in
   logs\.

____________________________________________________________________________

 LINKS
____________________________________________________________________________

 MOSS-Image model ........... https://github.com/OpenMOSS/MOSS-Image
 Engine (stable-diffusion.cpp) https://github.com/leejet/stable-diffusion.cpp
