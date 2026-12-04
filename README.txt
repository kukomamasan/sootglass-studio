SOOTGLASS STUDIO (v0.3.61)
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
   Exact mode renders at full size and quality. The fast modes (~2x / ~4x)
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

 - v0.3.61: TRY A NEW VARIATION OF A PICTURE YOU ALREADY MADE. Select an
   image in the 'Generated images' list, then click 'Variations' next to
   'Cut background'. Sootglass redraws that picture from itself: the scene
   stays in place, but the details are drawn again. A low strength keeps
   almost everything and mainly changes fine detail; a higher strength
   changes the picture more clearly while keeping its style and composition.
   The dialog asks for a strength from 0.05 to 0.95 (default 0.35), the
   number of variations (1 to 32, defaulting to the Images count), and the
   render speed: 'Exact (full quality)', '~2x faster (70%)' or '~4x faster
   (50%)'. The fast modes render a smaller draft and enlarge it with the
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
   (the totals include the model load; the ~2x/~4x totals do NOT include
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
