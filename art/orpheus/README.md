# Orpheus

The Orpheus drawings on the site, made with Orpheus Studio: a looping scene for each step on the home page
(`build`, `ship`, `gift`) and the faces that say hi on the projects page (`peek`).

`drawings/` are straight from the model we trained. `color.py` pairs the eyes of one with the mouth of another (`FACES`), draws
them through the model's own points with the corners rounded, and puts one flat color underneath. Keep it that simple: filled-in
dark mouths, white eyes, belly stripes and faces on the props all made it creepy. `make.py` has the props and the timing.

After a change, run `art/orpheus/export`. It writes the Studio projects here and the
images in `app/assets/images/orpheus`. It needs Studio at `~/sideprojects/tinker-first-session/studio` (or set
`ORPHEUS_STUDIO`), Node, rsvg-convert, ffmpeg and webp. The site itself needs none of that.

Each scene also has a still image, for people who don't want things to move.
