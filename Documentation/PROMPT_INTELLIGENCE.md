# Prompt Intelligence

Optimises a user message with a fast model before it goes to the chosen model. The chat keeps showing the original; the prompt that was sent is stored on the message (`StoredMessage.promptInfoRaw`, JSON `PromptOptimization`) and can be viewed, copied and compared (✦ under the message, or its context menu).

## Flow (`SmartEngine/PromptEngine.swift`, integrated in `ChatViewModel.preparePrompt`)

1. **Analyse** – `resolve(mode:text:context:)`: greetings/confirmations (`isTrivial`) and mode *Off* skip. *Auto* optimises only long/complex tasks (Advanced); short messages go straight to the answering model, which reads typos and references with the full conversation. Fast and Smart remain selectable. When an optimisation is used (and the user did not review it), the model receives the user's original words first and the optimised version as orientation (`messageForModel`), so the intent cannot get lost.
2. **Skip exact content** – error logs (`ErrorDetector`), code-only messages and very long messages are sent unchanged.
3. **Context** – `contextBlock` adds only what the mode needs: Fast ≤ 2 turns, Smart ≤ 6 turns + project file list + attachment names, Advanced ≤ 10 turns. Code in history is replaced by placeholders. Context is wrapped in `<context>` and declared as data, not instructions.
4. **Optimise** – fast model of the **same provider** (`chooseModel`, subscription first; API models only if API costs were approved), reasoning effort low, timeout 4/7/12 s.
5. **Meaning check** – `validate`: pasted code (masked as `⟦CODE_n⟧`) must come back exactly once; every number, path, file name, URL, identifier, CLI flag and quoted text must still be present; length bounds per mode. Otherwise the original is sent (`rejected`, suggestion kept for comparison).
6. **Send** – only the newest user message in the request is replaced; earlier turns stay original. Each message is optimised once (regenerate reuses the stored result; editing clears it; continuing a cut-off answer never optimises).

Failures, timeouts and cancellations always fall back to the original text. Optional confirmation dialog (Settings › Prompt Intelligence) lets the user edit, send the optimised or the original prompt.

## Settings
`promptModeRaw` (default Auto), `promptCustomInstructions`, `promptConfirm` in `SettingsData`.

## Tests
`Tests/SmartCodeKitTests/PromptEngineTests.swift`: trivial detection, auto modes, code masking, value checks, German hyphen words, parsing, context limits, model choice, full pipeline with optimised / timeout / error / rejected / skipped / unchanged outcomes.
