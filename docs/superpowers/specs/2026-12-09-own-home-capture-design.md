# HomeKeep v0.2 — Your own home: rooms, in-app 360° capture, LiDAR floor plans

## Context

v0.1 only runs on a seeded demo house. The user wants to use HomeKeep on their own house, from scratch, on their iPhone:
- start an empty home, add rooms, add items (items/reminders/label-reading/documents already work inside a room);
- each room gets a 360° view captured **inside HomeKeep** (no separate app or 360 camera);
- each room can get a floor plan scanned with **LiDAR** (RoomPlan); phones without LiDAR are told plainly they can't use that feature;
- navigation is simple: tap a room → its 360° view. No walking between rooms, so user rooms have no doorway arrows (the tour's bottom room strip switches rooms).

Agreed in conversation (my proposals, not objected to): items are placed by **tapping** in the 360° view; starting your own home clears the demo; the demo can be brought back from Account behind a warning that it erases your home.

**Non-goals:** multiple homes at once, doorway arrows between user rooms, non-rectangular floor plans, cloud sync/sharing, cars.
**Anti-goals:** losing real data without a clear warning; a capture flow that silently produces a broken 360°.

## Constraints and facts (verified)

- Xcode 16.2, iOS 18 target, Swift 5 mode, SwiftData. `PBXFileSystemSynchronizedRootGroup` → new `.swift` files under `HomeKeep/` compile automatically; `Tools/` at repo root does not.
- `xcode-select` points at CommandLineTools → builds use `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
- ARKit + RoomPlan exist in the simulator SDK (compile), but `ARWorldTrackingConfiguration.isSupported` / `RoomCaptureSession.isSupported` are false there. Camera/LiDAR can only be tested on the user's phone.
- `RoomCaptureSession.isSupported` is true only on LiDAR devices (iPhone 12 Pro and later Pro/Pro Max).
- `ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera` (iOS 16+) allows locking exposure/white balance; nil on phones without an ultra-wide camera → stitcher gain compensation is the fallback.
- `RoomCaptureViewDelegate` inherits `NSCoding` → coordinator needs `init?(coder:)` / `encode(with:)`. Doors/windows/openings carry `parentIdentifier` (iOS 17+) naming their wall.
- `NSCameraUsageDescription` already covers 360° capture. No new Info.plist keys; no `UIRequiredDeviceCapabilities`.
- Panorama convention (`Views/Tour/PanoramaView.swift`): equirect, yaw 0–360° left→right, pitch +90° top; direction `(cos p·cos y, sin p, cos p·sin y)`, y-up right-handed, same axes as ARKit world. Reviewer confirmed: not mirrored; increasing yaw = turning right.
- ARKit projection into the landscape `capturedImage`: `c = R_camᵀ(P − t_cam)`, skip if `c.z ≥ 0`, `u = fx·c.x/−c.z + cx`, `v = cy − fy·c.y/−c.z`; simd is column-major (`cx = intrinsics[2][0]`, `cy = intrinsics[2][1]`), pixel-centre origin.
- `FloorPlan` is a rectangle with openings on 4 walls and axis-aligned fixtures; scanned rooms are fitted to their bounding rectangle (L-shaped rooms draw as a rectangle — accepted for v0.2).

## Approach

**360°: ARKit-guided capture + pose-based stitching (chosen).** ARKit gives each photo's exact position, rotation and intrinsics, so each photo is projected straight into the equirect image — no feature matching, no ML. Dropped: iPhone Panorama mode (not available to other apps, <360°, no ceiling/floor); 360-camera import (user wants no extra gear/app); OpenCV/ML stitching (heavy, solves what ARKit already gives us). Vision fine-alignment is deferred until real captures show it's needed — raw photos are kept so rooms can be re-stitched without recapturing.

**Floor plans: RoomPlan `RoomCaptureView` → convert `CapturedRoom` into the existing `FloorPlan`**, so the existing Canvas drawing, pins and legend work unchanged.

## Design

### 1. Own home and rooms (simulator-testable)
- `App/HomeKeepApp.swift`: remove `DemoHouse.seedIfEmpty` from init.
- `Views/RootTabView.swift`: no `Home` → `WelcomeView` instead of the tabs.
- New `Views/Onboarding/WelcomeView.swift`: "Start My Home" → `NewHomeSheet` (name required, details optional, cover photo via PhotosPicker / existing `CameraPicker` in `ItemSheets.swift`); "Explore the Demo" → `DemoHouse.seed`.
- `Models/Models.swift`: computed `Home.isDemo` (`bundledCoverName == "demo_cover"`) — no migration, works on existing v0.1 installs.
- `Data/DemoHouse.swift`: `clearAll(_:)` deletes each `Home` individually (cascades), deletes saved capture folders, saves; `reset` = `clearAll` + `seed`; `seed` non-private.
- `Views/Account/AccountView.swift`: cover-photo change. Demo → "Start My Own Home": shows `NewHomeSheet` first; on Save it clears the demo and creates the home in one step (so the screen isn't torn down mid-flow). Own home → "Explore the Demo" behind a strong "this erases your home" confirmation. Update "Coming Next".
- New `Views/Rooms/RoomSheets.swift`: `RoomNameSheet` (add + rename).
- `Views/Rooms/RoomsView.swift`: "+" button, swipe-delete with confirmation naming what's lost, Edit/reorder (`onMove` rewrites `sortIndex`), new footer.
- `Views/Home/HomeView.swift`: "Add Room" card; empty-rooms prompt; hero uses the user's cover or a plain placeholder.
- After deleting any room/item/home: `ReminderScheduler.shared.refreshAll` so orphaned notifications are cancelled.
- Room thumbnails: `StoredPhoto` ids in `RoomsView`, `RoomDetailView`, `TourView`, `HomeView.RoomCard` include the primary point's uuid + panorama byte count so they refresh after a capture.

### 2. 360° capture (device) + stitcher (Mac-testable)
- New `Services/Capture/CapturePattern.swift` (pure): portrait-phone targets — horizon 12 × 30°, +45° ring 8, −45° ring 8, zenith, nadir (30). Order: horizon, up, down, ceiling, floor.
- New `Views/Capture/PanoramaCaptureView.swift`: full-screen `ARSCNView`; target dots re-positioned **every frame** at 2 m from the *current* camera position along each target direction (so they don't drift as the phone circles the body); centre reticle; arrow toward the next target when off-screen; "12 of 30".
  - Auto-capture when the camera's forward vector is within ~4° of the target and rotation has been steady ~0.4 s → haptic, dot turns green.
  - Each shot: `capturedImage` → JPEG on disk + full `camera.transform`, `intrinsics`, `imageResolution` in a JSON manifest. Kept permanently in `Application Support/Captures/<point uuid>/` (≈15–30 MB/room); deleted when the room/point is deleted, retaken, or the home is cleared.
  - Lock exposure + white balance after shot 1 when the configurable device exists; restore on exit.
  - "Stay in one spot" warning when the camera is > ~0.5 m from the running mean position of the shots so far (turning in place moves the phone ~0.3–0.4 m — that's fine). "Move slowly" when tracking is limited.
    - *As built:* the check compares estimated **body** positions (phone position pulled back 0.3 m along the level forward direction), limit 0.45 m, so turning in place never trips it.
  - *As built:* each shot also stores ARKit's raw feature points and, on LiDAR phones, a coarse grid of medium/high-confidence scene-depth samples unprojected to world space, in `CaptureManifest.points`. The stitcher uses them for depth (below).
  - "Finish" enabled after the horizon ring. Cancel discards the shots.
  - DEBUG self-check on the first shot: compare our projection of a test point with `ARCamera.projectPoint(_:orientation: .landscapeRight, viewportSize: imageResolution)` and log any mismatch (StitchCheck can't catch a wrong ARKit assumption).
  - `!ARWorldTrackingConfiguration.isSupported` → "360° capture needs your iPhone's camera" (what the simulator shows).
- New `Services/Capture/PanoramaStitcher.swift` (Foundation/CoreGraphics/ImageIO/simd only — compiles on macOS):
  - Output 4096 × 2048, float RGB+weight accumulators (~134 MB), frames decoded one at a time, rows in `concurrentPerform`, each frame limited to its yaw/pitch bounding box (full yaw range near the poles).
  - **Parallax handling:** for each output direction `d`, the 3-D point is `P = mean camera position + 2.5 m·d` (proxy sphere); project `P` into each frame with its full pose (formula above), bilinear sample, feather weight by distance to image edges.
    - *As built:* a fixed 2.5 m sphere ghosted visibly in StitchCheck's box rooms (mean abs error 17–22). `RoomDepth` replaces it with a per-direction distance (16 yaw × 6 pitch cells of inverse depth): the median of measured points in each cell first, then photometric matching between overlapping shots where points are missing, then a median filter and smoothing. With measured points the box-room error drops to 7–12.
  - Per-frame gain compensation from overlap luminance (clamped ~0.7–1.4).
  - Holes (finished early): fill with row-average colour, softened across rows — never black.
  - Returns `startYaw` = yaw of shot 1's forward (−z) in viewer convention.
- Saving: create/replace the room's primary `CapturePoint` (`panorama` = JPEG q≈0.85, `capturedAt`, `startYaw`, plan position = plan centre if a plan exists, else 0). Progress UI "Building your 360° view…" off the main actor.
- Room menu "Rebuild 360° View" re-stitches from the kept photos (for when the stitcher improves).

### 3. Placing items
- `PanoramaCamera` (`Views/Tour/PanoramaView.swift`): add `direction(at: CGPoint, in: CGSize) -> (yaw, pitch)` — inverse of `project`.
- New `Views/Items/PlacementViews.swift`:
  - `PlaceInPanoramaView(spot:)`: full-screen `PanoramaView` + the room's other pins; **tap** drops/moves the item's pin; "Done" saves `panoYaw/panoPitch` (yaw normalised 0–360).
  - `PlaceOnPlanView(spot:)`: `FloorPlanView` with tap-to-place.
- `Views/Rooms/FloorPlanView.swift`: `PlanLayout.planPoint(from:)` (inverse of `point`); optional `onTap`; draw `.opening` as a plain gap; user-captured points (`bundledPanoramaName == nil`) drawn as a dot without the direction cone (scan and 360° are separate sessions, heading unknown).
- `Views/Items/ItemSheets.swift` `AddItemSheet`: new spots start unplaced (nil plan position, avoids stacked pins); `onAdded(Spot)` callback.
- `Views/Rooms/RoomDetailView.swift`: after Add Item, if the room has a 360°, open `PlaceInPanoramaView` for it. Default tab = tour when there's a 360° but no plan. Empty-state buttons "Capture 360° View" / "Scan Floor Plan". Toolbar menu: Rename, Retake 360°, Rebuild 360°, Rescan Floor Plan, Delete Room.
- **Retake / rescan clears existing positions** (360° pins on retake, plan pins on rescan) — the confirmation says so — and the room then shows "N items need placing" which walks through them one by one (skippable).
  - *As built:* the row appears only right after a capture or scan saves, listing the items that lost their position (or, on a room's first capture or scan, every unplaced item). Items you skip, or leave unplaced on purpose (the demo's water shutoff under the sink), aren't asked about again. Each item's ⋯ menu can place or move it any time.
- `Views/Items/ItemDetailView.swift`: "Place" action (In 360° View / On Floor Plan).
- `Views/Tour/TourView.swift`: room strip lists only rooms with a 360°; `RoomsView` Tour button disabled when none.

### 4. LiDAR floor plan (device) + converter (Mac-testable)
- New `Views/Capture/RoomScanView.swift`: `RoomCaptureView` in a representable; coordinator implements `RoomCaptureViewDelegate` incl. NSCoding stubs; `shouldPresent` → true, `didPresent` → result; Done → stop → processed result → Save → `room.floorPlan = plan`, move capture points to plan centre. `!RoomCaptureSession.isSupported` → "Floor plan scanning needs an iPhone with LiDAR (iPhone 12 Pro or later Pro models). You can still capture a 360° view and add items."
- `RoomPlanAdapter` (iOS-only, same file): `CapturedRoom` → plain `ScannedRoom` structs (transform, dimensions, category, identifier, parentIdentifier).
- New `Services/Capture/FloorPlanBuilder.swift` (pure): `ScannedRoom` → `FloorPlan` in **centimetres**:
  - Dominant wall angle via length-weighted circular mean of 4θ; rotate to align. World x → plan x, world z → plan y (not mirrored). Wall-endpoint bounding box → width/depth; width = longer side.
  - Openings: side from `parentIdentifier`'s wall, else nearest side; `start` = (centre − length/2) along that wall from its top/left end, clamped; doors `hingeAtStart = true`.
  - Objects → fixtures (refrigerator→fridge, stove/oven→range, sink, bed, sofa, table, chair, toilet, bathtub→tub, television→tv, fireplace→woodStove, storage/dishwasher/washerDryer→counter, stairs skipped); w/h swapped when rotated ~90°.
  - Labels: US measurement system → `14′ 2″` (demo's primes), else `4.32 m`.
- `Models/FloorPlan.swift`: add `Opening.Kind.opening` (existing data still decodes).

### 5. Wrap-up
- README: "Make your own home" (capture tips: phone upright, hold it out and turn on the spot, good light), feature list, milestones.
- Save this design as `docs/superpowers/specs/2026-12-09-own-home-capture-design.md`.

## Verification

1. Every phase: `DEVELOPER_DIR=… xcodebuild -project HomeKeep.xcodeproj -scheme HomeKeep -destination 'platform=iOS Simulator,name=iPhone 16 Pro' build` → BUILD SUCCEEDED, no new warnings.
2. **StitchCheck** (`Tools/StitchCheck/main.swift`, `swiftc -O` with `CapturePattern.swift` + `PanoramaStitcher.swift`, binary in scratchpad): render 30 synthetic portrait pinhole frames from `DemoHome/demo_pano_kitchen.jpg` with camera positions on a 0.35 m circle (turning in place), stitch, compare to the original (mean abs error threshold); repeat with ±1° rotation noise and a missing ring; write output JPEGs and look at them.
3. **PlanCheck** (`Tools/PlanCheck/main.swift`): synthetic 4.3 × 3.4 m room rotated 30° with door, window, fridge (with and without `parentIdentifier`) → assert width/depth, opening sides/offsets, fixture position.
4. **Simulator run** (simctl install/launch + screenshots): Welcome → new home → add/rename/reorder/delete rooms → add item → "needs your iPhone's camera" / "needs LiDAR" messages → Account demo ↔ own-home switches with warnings.
5. **On the user's phone** (only they can): capture one room, scan it (if Pro), place an item both ways; check the DEBUG projection log. Their result decides whether Vision fine-alignment is next.

## Delivery

Branch `own-home`, one commit per phase, the app builds after each. Push / merge to `main` when the user says so.

## Calls I made (for the user to check)
- Raw capture photos are kept (~15–30 MB/room) so rooms can be re-stitched without recapturing.
- Retaking a 360° or rescanning a plan clears item positions and walks you through re-placing them.
- L-shaped rooms are drawn as their bounding rectangle.
- Floor plans are stored in centimetres; labels follow the phone's unit setting.

## Changes made while building

- Depth-aware stitching (`RoomDepth`) instead of the fixed proxy sphere, fed by points saved during capture. See section 2.
- The drift warning measures body position rather than phone position. See section 2.
- The "needs placing" prompt shows only after a new capture or scan. See section 3.
- New items start unplaced. Add Item goes straight to tap-to-place in the 360° view when the room has one, otherwise on the floor plan.
- Deleting a room or item from its own screen closes the screen first and deletes a moment later, so SwiftUI never draws a deleted model.
