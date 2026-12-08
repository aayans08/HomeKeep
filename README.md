# HomeKeep

An iPhone app that keeps the full record of a house: what's installed in each room, when it was serviced, when it's due again, and the receipts and manuals that go with it. You find things by walking through a 360° tour of the house, the way Street View works for a street.

This first build (v0.1) runs on a demo house so you can see the whole flow before capture is built.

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

The iOS Simulator works for everything except the camera.

## What's in v0.1

- **Home**: the house photo, a "Needs Attention" list of upcoming upkeep, and the rooms.
- **360° tour**: a real look-around viewer (SceneKit). Drag to look, pinch to zoom, tap an item's pin to open it, tap a doorway arrow to move rooms.
- **Floor plans**: drawn natively in SwiftUI Canvas with walls, doors, windows and fixtures. Capture points and item pins sit on top.
- **Item pages**: upkeep with Mark Done, details, the history of the spot (the old Whirlpool stays in the fridge spot's history after the Samsung replaces it), and documents you can attach and preview.
- **Replace an item**: photograph the label and the app reads the brand, model and serial with Apple's Vision text recognition. Suggested reminders are filled in.
- **Reminders**: local notifications at 9 AM on each task's due date.
- **Upkeep, Records and Account tabs**: everything due, a searchable history and document list, and a demo reset.

All data stays on the phone in SwiftData. Nothing is uploaded.

## How the code is laid out

```
HomeKeep/
  App/          HomeKeepApp.swift (app entry, database setup)
  Models/       SwiftData models and the FloorPlan drawing format
  Data/         DemoHouse.swift (the sample house)
  Services/     ImageStore, ReminderScheduler, LabelReader (Vision OCR)
  Views/        One folder per tab, plus Tour/ (360° viewer) and Components/
  DemoHome/     Five 360° room photos and two flat photos for the demo
```

The data model, in one line each:

- **Home** has **Rooms**.
- A **Room** has **CapturePoints** (one 360° photo each, with **Doorways** to other rooms) and **Spots**.
- A **Spot** is a place in a room, like "Refrigerator". It holds every **Item** that has ever been there, plus a **LogEntry** history.
- An **Item** is the specific appliance (brand, model, serial, warranty), with **UpkeepTasks** and **Documents**.

Panorama directions use yaw 0 to 360° from the left edge of the image to the right, and pitch +90° (ceiling) to −90° (floor). Pins and doorway arrows are stored in those terms.

## If something looks wrong

- **A panorama is upside down**: set `flipTextureVertically` to `true` in `Views/Tour/PanoramaView.swift`.
- **Pins sit off their objects**: the demo pin angles were measured by hand. They live in `Data/DemoHouse.swift` as `pano: (yaw, pitch)`.
- **The build fails**: copy the first error from Xcode's Issue navigator (⌘5) and send it over.

## Next milestones

1. **Guided 360° capture**: ARKit shows dots to aim at and takes each photo automatically when it lines up. Because ARKit reports the exact angle of every frame, the photos can be placed straight into a 360° image without guesswork.
2. **LiDAR floor plans**: RoomPlan scans each room and fills in the same FloorPlan format the demo uses, and capture points land on the plan automatically.
3. **Builder handoff**: export a home record and send it to a buyer (the Fernway pitch).
4. **Cars**: the same Spot/Item/Task model, with mileage-based reminders.

## Credits

Demo room photos come from [Poly Haven](https://polyhaven.com) (CC0): `kiara_interior`, `lythwood_lounge`, `relax_inn_seaview_suite`, `modern_bathroom`, `lebombo`. The demo house is stitched together from five different buildings. Brands, model numbers and dates are sample data.
