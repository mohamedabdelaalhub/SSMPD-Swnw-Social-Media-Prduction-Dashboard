# Art kit: the drawing style for Swnw and Dr. Dina

Plain Node, no packages, no paid calls. It builds an SVG scene inside the brand layout and takes a PNG with the installed Chromium (global `playwright`).
Approved look: `refs/*.webp`. Open them first.

## Quick start (an unattended run follows these 10 lines)
1. `git pull`, then open `refs/*.webp` and the covers of the page's last 5 illustrated items. Note who, room and pose: none may repeat.
2. Write the story in one sentence: who, feeling, gesture, place, light.
3. Pick a row in the topic table and copy the nearest file in `scenes/` to a new file in your scratch folder (keep the kit itself unchanged).
4. In the copy set `const D='<absolute path>/docs/templates/art-kit/'`, then change `who, skin, hair|hijab, top, expr, yaw, tilt`, the room, the palette and the props.
5. Set the words in `L.post({...})` or `L.point({...})`. Put `<i>…</i>` round the key word. Keep the real source in `src`.
6. Render: `node docs/templates/art-kit/make.js <scene.js> <out.png>`. Every font must print `loaded`.
7. Look at the full picture, then zoom: `node …/make.js <scene.js> z.png x y w h 2` on the face and on each hand.
8. Write the worst faults, fix them, render again. At most five rounds.
9. Tick the checklist below. One «no» after round five = objects-only scene or a photo. Never publish it.
10. Upload the PNG with the usual gateway call and write who / room / pose in the daily summary.

## Files
| File | What it gives |
|---|---|
| `body.js` | `person({...})`: a whole half figure in one call; `parts:1` returns `{all, main, near, far, nearHand, farHand}` so an arm can pass in front of someone else |
| `face.js` | one head for every angle: `yaw` 0 = front, 20–30 = three-quarter to the right |
| `hair.js` | `short` (short, side, crop, receding, curly), `long` (long, bob, bun, pony), `hijab` |
| `hands.js` | poses `rest`, `grip`, `pinch`, `fist`, `open` |
| `objects.js` | water glass, medicine box (no brand), blister, thermometer, phone, mug, pillow, laptop, clock, notebook, pencil, plant, lamp, bowl, picture frame, blood-pressure device |
| `rooms.js` | `living`, `sofa`, `kitchen`, `clinic`, `chair` (waiting chair), `bedroom`, `blanket`, `study` (desk), `table`, `window`, `curtain`; light: `glow`, `shaft`; end: `logoShade`, `fade`, `finish` |
| `layout.js` | `post` (both brands), `point` (beige Dr. Dina slide), `photo` (real photo), `layer` (transparent reel layer), `svg` (the art alone, to place in another approved shell such as the Swnw carousel slides) |
| `check/sheet.js` | `SHEET=people\|faces\|props\|rooms node make.js check/sheet.js out.png` after any change to the kit |

## person() in short
```js
person({who:'woman',            // woman man grandma grandpa boy girl (children look 6–9)
  skin:'wheat',                 // fair wheat tan brown
  hijab:'teal', under:'#1d5d70',// or hair:{style:'bun',col:'brown'}
  expr:'worried',               // calm smile worried pain tired asleep reading; fine tune with x:{open,bi,bo,cor,gx,gy}
  yaw:24, pitch:4, tilt:-3, glasses:1, beard:.3, moustache:1, sweat:1, fever:1,
  top:{type:'blouse',cloth:'cream',short:0},        // tee blouse shirt polo hoodie galabeya
  near:{hand:[-60,470],rot:-25,pose:'rest',top:1},  // near = left arm in the picture; hand = wrist; top = in front of the head
  far:{hand:[250,262],elbow:[372,500],rot:180,sx:-1,pose:'grip',held:…}})
```
- Units: eye line 0, chin 188, collar about 250, shoulders at y 320. Place with `K.T(x,y,0,scale,…)`; scale .8–.88 for one person. Leave out an arm and it hangs down; pass `null` and it is not drawn.
- Mirror: `K.T(x,y,0,scale,person(...),-1)`. Turn a held object with digits back with a second `-1`. If the room light then comes from the wrong side, pass `L:-1`.
- `grip`: `hand` is the centre of the held object, and the forearm comes from below. Left hand in the picture: `rot:0`. Right hand: `rot:180, sx:-1` and turn `held` by 180 and mirror it (see `water-kidney.js`).
- If the elbow goes the wrong way, set `elbow:[x,y]`.

## Topic → pose, head, props
| Topic | Who and expression | Pose | Room and props |
|---|---|---|---|
| Child fever, cough | mother + child, `worried` + `tired`, `fever:1` | hand on the forehead, thermometer | living room, lamp |
| Headache, migraine | woman or man, `pain` | fingers on the temple | bedroom or study, phone, lamp |
| Memory, dizziness | older man or woman, `worried` | fingers on the temple, eyes up | study, chair, books |
| Night sweats, poor sleep | man, `worried` or `tired`, `sweat:1` | hand on the chest | bedroom, fan, pillow, clock |
| Kidney, water, heat | woman or man, `smile`, front view | holding a glass | kitchen, fruit bowl, plant |
| Blood pressure, heart | man with glasses or older woman, `calm` / `tired` | hand on the chest or on the table | clinic or living room, pressure device |
| Stomach, colic | girl, boy or woman, `pain` | hand on the belly (`hand:[-40,520]`) | sofa, water glass, bowl |
| Exams, neck, screen | student, `tired` | grip on a phone, hand on the neck | study, laptop, notebook, mug |
| Taking medicine safely | objects only or older woman, `calm` | open palm | kitchen table, plain box, blister, glass, clock |
| Booking, check-up | anyone, `smile` | phone in hand | clinic, waiting chair |
| Diary, tips, numbers | objects only | none | table: notebook, pencil, mug, clock, lamp |

## Checklist (every answer must be yes)
- [ ] At 180 px wide the face (or main object) and the title read first, and the feeling fits the words.
- [ ] Eyes look the same way, the mouth is closed and natural, nothing cuts through the face.
- [ ] Each hand has five fingers, the thumb is on the right side, and the wrist goes into a cuff or a forearm. Back of a right hand, fingers up: thumb on the left.
- [ ] Every arm can be followed to a shoulder; no gap, no hard cut, nothing seen through clothes.
- [ ] One light direction; everything that stands on a surface has a contact shadow.
- [ ] 4–6 props that tell the topic. None under the title, logo, button, source or footer.
- [ ] The logo is easy to read (bright room: add `M.logoShade()`).
- [ ] Zones, frame, fonts, Western digits and source are unchanged.
- [ ] Modest clothes, Egyptian look, no real person, no doctor, no blood, no brand or medicine name.
- [ ] Face, room and pose differ from the page's last 5 illustrated items.

**Hard rule:** after five rounds a wrong face or hand = objects-only scene or a real photo. Never publish it.

## Real photos
`PHOTO=/abs/file.jpg node make.js scenes/photo-post.js out.png`. `fx,fy` = centre of the face or object inside the photo (0–1), `tx,ty` = where it should land on the page, `zoom` ≥ 1. A face must land between y 200 and 500 (`ty` .15–.37) and never under the logo.
- `op=stock`: download the large URL. If the run prints `photo is too small`, take another hit. Prefer side light, a calm background and one clear subject.
- `op=image`: ask for a wide shot, soft window light from the upper right, the subject in the upper half, calm space below, modest clothes, no text or logo.
- Check the result for skin colour: if skin turns blue or purple, choose a brighter photo or set `bright:1.1`.

## Reels
Write one small scene file per layer (room, figure, front objects) that ends with `L.layer({art:s,out})`, render each with `ART_H=1920 node make.js …` (transparent PNG, 1080×1920; `M.window`, `M.sofa`, `M.table` and figures work at any height, full rooms are drawn for 1350), and move them a little (light parallax). Limits are in `docs/claude-content-style.md`, «Drawing style».

## Measured cost
1–7 s per picture on the shared cloud machine (1–2 s when it is quiet, 3–7 s when it is busy), one browser, closed after each render, zero paid calls.

## Still weak: avoid
Full figures and feet, several people touching, teeth and wide-open mouths, crying, thin tools in use (pen, needle), babies under 5, hair in wind, exact anatomy. Use a photo, a clean diagram or objects instead.
