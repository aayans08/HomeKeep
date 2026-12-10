# HomeKeep

An iPhone app that keeps the full record of a house: what's installed in each room, when it was serviced, when it's due again, and the receipts and manuals that go with it. You find things by opening a room and looking around its 360° view.

Version 0.2 lets you build the record of your own home: add rooms, capture each one in 360° with the iPhone camera, scan floor plans with LiDAR, and pin your things where they are. The demo house is still there if you want to look around first.

## Run it on your iPhone

You need a Mac with Xcode 16 or newer (free on the Mac App Store) and your iPhone with a USB cable.

1. Clone the repo and open `HomeKeep.xcodeproj` in Xcode.
2. Click the **HomeKeep** project in the left sidebar, pick the **HomeKeep** target, then open **Signing & Capabilities**.
3. Under **Team**, choose **Add an Account…** and sign in with your Apple ID. Then pick your name ("Personal Team").
4. If Xcode says the bundle identifier is taken, change `com.aayanshah.HomeKeep` to something unique, like `com.yourname.HomeKeep`.
5. Plug in your iPhone, unlock it, and pick it from the device menu at the top of Xcode.
6. On the iPhone, turn on **Settings › Privacy & Security › Developer Mode** (it restarts the phone).
7. Press **Run** (⌘R). The first time, the phone may refuse to open the app. Go to **Settings › General › VPN & Device Management**, tap your Apple ID, and choose **Trust**.

With a free Apple ID the app stops opening after 7 days. Press Run again to reinstall it. A paid Apple Developer account ($99/year) removes that limit and is needed for TestFlight.

The iOS Simulator runs everything except 360° capture and floor-plan scanning, which need the real camera and LiDAR scanner.

## Make your own home

1. On the welcome screen, tap **Start My Home**. Give it a name and, if you like, a cover photo. (Already exploring the demo? Go to **Account › Start My Own Home**. That replaces the demo.)
2. Add your rooms with **Add Room** on the Home tab or **+** on the Rooms tab. Swipe to delete a room; tap **Edit** to reorder.
3. Open a room and tap **Capture 360° View**. See the tips below.
4. On an iPhone with LiDAR, tap **Floor Plan › Scan Floor Plan** and walk slowly around the edge of the room.
5. Tap **Add Item**, fill in what you know, then tap where the item is in the 360° view.

The room's **⋯** menu has Rename, Retake 360° View, Rebuild 360° View, Rescan Floor Plan and Delete Room. Retaking or rescanning moves things around, so the room then lists the items that need placing again. You can skip any you don't want pinned.

To get the demo back, use **Account › Erase My Home and Load the Demo**. It asks first because it deletes your home.

### Getting a clean 360° view

- Stand in the middle of the room and stay on that spot. Turn your whole body, not just your wrists. If you drift, the app says **Stay in one spot**.
- Hold the phone upright at chest height, close to your body.
- Aim the ring at each dot and hold still for a moment. The photo takes itself and the dot turns green.
- There are 30 dots: a ring of 12 at eye level, a ring of 8 looking up, a ring of 8 looking down, then the ceiling and the floor. You can tap **Finish** once the eye-level ring is done; any gaps are filled with nearby colour.
- Turn the lights on and open the curtains. On most iPhones the camera's brightness is locked after the first photo so the photos match; the stitcher evens out any difference that's left.
- Things close to the camera (a chair you're standing next to) stitch less cleanly than walls and furniture across the room.

The original photos are kept (about 15–30 MB per room), so **Rebuild 360° View** can re-stitch a room when the stitcher improves, with no need to capture it again. They're deleted with the room.

### Floor plans

Floor plan scanning uses Apple's RoomPlan and needs a LiDAR scanner, which the Pro and Pro Max iPhones have from the iPhone 12 Pro on. Other iPhones show a message saying so and can still do everything else.

Plans are stored in centimetres, and the labels follow your iPhone's measurement setting (feet and inches in the US, metres elsewhere). Rooms that aren't rectangles (an L-shape, say) are drawn as the rectangle around them.

## What's in the app

- **Home**: your cover photo, a "Needs Attention" list of upcoming upkeep, and the rooms.
- **360° view**: a look-around viewer (SceneKit). Drag to look, pinch to zoom, tap an item's pin to open it. The room strip at the bottom switches rooms. The demo also has doorway arrows between rooms.
- **360° capture**: ARKit guides you to each photo and records exactly where the camera was pointing. The stitcher places every photo straight into the 360° image from that pose. It uses ARKit's tracked points (and LiDAR depth when the phone has it) to tell how far away the walls are, which keeps the seams lined up.
- **Floor plans**: drawn in SwiftUI Canvas with walls, doors, windows and fixtures. Scans from RoomPlan are converted into the same format as the demo's hand-drawn plans.
- **Item pages**: upkeep with Mark Done, details, the history of the spot (the old Whirlpool stays in the fridge spot's history after the Samsung replaces it), and documents you can attach and preview. Place or move an item from its **⋯** menu.
- **Replace an item**: photograph the label and the app reads the brand, model and serial with Apple's Vision text recognition. Suggested reminders are filled in.
- **Reminders**: local notifications at 9 AM on each task's due date.
- **Upkeep, Records and Account tabs**: everything due, a searchable history and document list, and switching between your home and the demo.

All data stays on the phone in SwiftData. Nothing is uploaded.

## How the code is laid out

```
HomeKeep/
  App/          HomeKeepApp.swift (app entry, database setup)
  Models/       SwiftData models and the FloorPlan drawing format
  Data/         DemoHouse.swift (the sample house), HomeStore.swift (create/delete homes, rooms, items)
  Services/     ImageStore, ReminderScheduler, LabelReader (Vision OCR)
    Capture/    CapturePattern (the 30 dots, shot format), PanoramaStitcher, RoomDepth,
                FloorPlanBuilder (RoomPlan scan → FloorPlan), CaptureStore (photo folders), PanoramaLibrary
  Views/        One folder per tab, plus Tour/ (360° viewer), Capture/ (capture and scan screens),
                Onboarding/ (welcome screen) and Components/
  DemoHome/     Five 360° room photos and two flat photos for the demo
Tools/
  StitchCheck/  Mac test for the stitcher (see below)
  PlanCheck/    Mac test for the floor-plan converter
```

The data model, in one line each:

- **Home** has **Rooms**.
- A **Room** has **CapturePoints** (one 360° photo each; demo rooms also have **Doorways** to other rooms) and **Spots**.
- A **Spot** is a place in a room, like "Refrigerator". It holds every **Item** that has ever been there, plus a **LogEntry** history.
- An **Item** is the specific appliance (brand, model, serial, warranty), with **UpkeepTasks** and **Documents**.

Panorama directions use yaw 0 to 360° from the left edge of the image to the right, and pitch +90° (ceiling) to −90° (floor). Pins and doorway arrows are stored in those terms. These are the same axes ARKit uses, so a captured photo's direction converts straight into a yaw and pitch.

### Checking the stitcher and plan converter on a Mac

Neither tool needs an iPhone. Run them from the repo root.

```
swiftc -O HomeKeep/Services/Capture/CapturePattern.swift HomeKeep/Services/Capture/PanoramaStitcher.swift \
  HomeKeep/Services/Capture/RoomDepth.swift Tools/StitchCheck/main.swift -o /tmp/stitchcheck
/tmp/stitchcheck HomeKeep/DemoHome/demo_pano_kitchen.jpg /tmp/stitch-out
```

StitchCheck makes fake iPhone photos from a demo 360° image (with the camera circling as it would in your hand), stitches them back together and compares the result with the original. It also writes the stitched images to the output folder so you can look at them.

```
swiftc -O HomeKeep/Models/FloorPlan.swift HomeKeep/Services/Capture/FloorPlanBuilder.swift \
  Tools/PlanCheck/main.swift -o /tmp/plancheck && /tmp/plancheck
```

PlanCheck feeds made-up room scans with known answers through the converter and prints PASS or FAIL for each check.

## If something looks wrong

- **A panorama is upside down**: set `flipTextureVertically` to `true` in `Views/Tour/PanoramaView.swift`.
- **A captured 360° view has doubled edges or broken seams**: you probably moved while turning. Retake it and stay on one spot. If it keeps happening, run the app from Xcode and capture again. The Xcode console prints a line starting `HomeKeep capture projection check` after the first photo. Send that line over.
- **Pins sit off their objects**: in your own rooms, open the item's **⋯** menu and choose **Move in 360° View**. Demo pin angles live in `Data/DemoHouse.swift` as `pano: (yaw, pitch)`.
- **The build fails**: copy the first error from Xcode's Issue navigator (⌘5) and send it over.

## Next milestones

1. **Sharper stitching if needed**: if real captures show small seams, add a fine-alignment pass with Apple's Vision image registration. The kept photos mean existing rooms can be rebuilt with it.
2. **Builder handoff**: export a home record and send it to a buyer (the Fernway pitch).
3. **Cars**: the same Spot/Item/Task model, with mileage-based reminders.

## Credits

Demo room photos come from [Poly Haven](https://polyhaven.com) (CC0): `kiara_interior`, `lythwood_lounge`, `relax_inn_seaview_suite`, `modern_bathroom`, `lebombo`. The demo house is stitched together from five different buildings. Brands, model numbers and dates are sample data.
