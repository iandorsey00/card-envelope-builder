# Card & Envelope Builder

A local macOS app for designing folded cards and addressed envelopes. Check the PDF size, see which edge enters the printer first, and rehearse the flip before using your cardstock.

## Get started

1. Download the Apple silicon and Intel build for macOS 13 or later. [Latest release](https://github.com/iandorsey00/card-envelope-builder/releases/latest)
2. Extract the ZIP and open **Card & Envelope Builder**. Open **Pine and Finch.cardenv** for a fictional example.
3. Open **Print setup** and choose the paper and feeder. Select **Play animation** for the loading sequence. The diagram and written steps are also available with Reduce Motion.

Every prepared job uses one copy, one side, and `print-scaling=none`. **Save proof** exports the prepared portrait PDF. **Check printer settings** uses document-free IPP validation on the selected local CUPS queue. Envelope print setup confirms each side in the app. The printing CLI also supports individually confirmed jobs.

The hardware workflow was tested on an Epson ET-8550. The editor and offline PDF preparation work without a printer. Only the ET-8550 profiles are included. The envelope workflow uses Cassette 2 for fronts and the rear top feeder for backs.

## Updates

On macOS, choose **Card & Envelope Builder → Check for Updates…** to review the version, release notes, and size. Save edited documents before approving the replacement. The app keeps a rollback copy and reopens after installation.

Run `./update-app.sh` to update an installed app from the latest stable GitHub release or install under `~/Applications` if the app is absent. Use `--app "/path/Card & Envelope Builder.app"` for a different destination you can write to. Use `--build-from /path/to/checkout` to build from a clean checkout after a fast-forward-only update. Use `--rollback "/path/to/the/rollback.app"` with the same destination to restore the backup. The updater prints the backup location.

GitHub publishes the macOS ZIP and its SHA-256 checksum. The updater verifies the archive, bundle version, architecture, and macOS code signature. Releases use ad hoc signing, which verifies code integrity. Developer ID signing would be needed to authenticate the publisher through macOS. Ordinary updates use system tools and leave your address book, preferences, templates, and documents in place.

## Source and tests

- [Builder app](card-envelope-builder/README.md) contains the SwiftUI editor, PDF export, and loading guides.
- [Printing module](et8550-printing/README.md) contains the reusable Swift library, CLI, and calibration recorder.

Run `swift test --package-path card-envelope-builder` and `swift test --package-path et8550-printing`. The tests use fictional artwork and simulated printers. The app and CLI use macOS frameworks and CUPS, with no third-party packages.

## License

[MIT](LICENSE)
