# Player animation / grip / first-person update

## Done and verified (screenshots + numbers, tools/anim_test)
- player/AimStance.gd: aimed run now plays the run clip (threshold 3.0 -> 2.2); get_meta error spam removed.
- player/FirstPersonBody.gd + PlayerCamera.gd: first-person camera stays in front of / above the neck (no shoulder blob), head hidden.
- weapons/WeaponArmIK.gd: thumb follows the weapon; automatic grip fit (palm on the mesh, fingers close until the tip touches);
  results are baked in weapons/GripFitData.gd (FIT_RUNTIME = false: no hand twitching). Body recoil per shot (spine/chest/shoulder).
- weapons/controller/*: gait-synced gun sway while aiming+moving; first-person ADS (hold the aim button ~0.4 s: sight in the middle of the screen,
  works for m4 / akm / uzi / shotgun / pistol; tap to leave); per-weapon ADS tuning in WeaponBase.gd (ADS_DEPTH / ADS_FRAC / ADS_SIGHT_H).

## Known problems (not finished)
- Uzi grip is still wrong (right hand not on the pistol grip). The uploaded reference model (اوزي_مع_انميشن) is the way to fix it.
- ADS for uzi / shotgun / pistol is not perfectly centred yet (sight 3-6 cm off); m4 and akm are centred.
- Shotgun/akm fingertips 2-4 cm from the mesh on some fingers.
- Transitions between animations / max accel when walking back while aiming (~17 m/s2) not smoothed yet.
- SWAT skin has no baked grip data (only the default skin is baked).

## Test
godot res://tools/anim_test/AnimTest.tscn -- /tmp/out [step_prefix]   (needs the assets in your repo; renders screenshots + report.txt)
