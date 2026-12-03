# Android port history and investigation notes

The `main` branch retains the history of `abilliontokens/sims2-recomp` at
`8ce155d`. The Android branch imports its original SDK submodule snapshot at
`adc40ab688be14da932514bd9f6f59a29dab3c65`, then adopts the Android host and
SDK from `datfooldive/PES5-Android` at
`e983f4444860c45d15809eaee0d22616d9de94d7`. The SDK is vendored so that the
Android-specific changes are versioned together with the app.

The dated files in `investigations/` are historical working notes, not a
statement that every hypothesis was confirmed. Some refer to local logs,
screenshots, builds and symbol files under `out/`; those artifacts are not
part of this repository. They can contain private device information or game
data. The project also excludes the game image, extracted assets and generated
recompiled code.

The November 10 save crash remains unresolved in this snapshot. The notes
describe the captured use-after-free evidence and the diagnostic build that
was prepared to investigate the loader handoff. Do not interpret the
existing null-callback workaround or diagnostic hooks as a complete fix.
