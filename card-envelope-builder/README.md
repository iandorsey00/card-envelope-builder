# Builder app

The native macOS editor saves editable `.cardenv` files locally. The card uses landscape US Letter with one full sheet per side. The envelope front uses a 6 × 9 inch sheet. New documents use system fonts and the folded card and postal envelope layout. The centered layout offers a separate optional font choice.

Add photos to either card side, edit the text, then use **Export PDF** for one surface or both card sides. Export reports text that exceeds its frame. Positioned projects also support an editable greeting, knockout label, artwork frame, QR frame, and fold guide.

## Print setup

- **Cardstock** follows the media setting appropriate to your stock. For the rear feeder with Letter / Plain Paper, select the matching cardstock profile and confirm Thick Paper on the printer. Use the separate manual-slot profile for compatible Card Stock 1 media.
- **Second side** uses **Reload after printing the interior** on the exterior. The guide shows the end-over-end flip and the prepared proof changes from 90° to 270° so the orientations agree with the reload.
- **Envelopes** show which face points up and which edge feeds first. The Cassette 2 front guide uses address-side-down loading. The back guide shows the rear-feeder orientation. The Builder prepares the envelope front. Use a separate PDF for the back.

Choose **Find queues** to select your printer. **Check printer settings** checks advertised options and runs IPP `Validate-Job`. **Exact job settings** shows the requested ticket. A successful validation checks reported capabilities. Verify physical fit, output orientation, and Thick Paper at the printer.

Use **Save proof** for the portrait preview. Use the landscape artwork PDF as input when following [the CLI workflow](../et8550-printing/README.md) with a rotation. This applies the rotation once.

## Build

Run `swift test` and `./build-app.sh` from this folder. Keep `../et8550-printing` adjacent. The app is built for the current Mac and signed locally. To choose an output location, pass an unused `.app` or `.zip` path to `build-app.sh`.
