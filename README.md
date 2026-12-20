# Card & Envelope Builder

A local macOS app for designing folded cards and addressed envelopes. Check the PDF size, see which edge enters the printer first, and rehearse the flip before using your cardstock.

## Get started

1. Download the Apple silicon and Intel build for macOS 13 or later. [Latest release](https://github.com/iandorsey00/card-envelope-builder/releases/latest)
2. Extract the ZIP and open **Card & Envelope Builder**. Open **Pine and Finch.cardenv** for a fictional example.
3. Open **Print setup** and choose the paper and feeder. Select **Play animation** for the loading sequence. The diagram and written steps are also available with Reduce Motion.

Every prepared job uses one copy, one side, and `print-scaling=none`. **Save proof** exports the prepared portrait PDF. **Check printer settings** uses document-free IPP validation on the selected local CUPS queue. Use the separate CLI for physical printing, with confirmation for each job.

The hardware workflow was tested on an Epson ET-8550. The editor and offline PDF preparation work without a printer. Only the ET-8550 profiles are included. The 6 × 9 cassette profile is opt-in. Check that the stock fits flat and the printer recognizes its size and media type.

## Source and tests

- [Builder app](card-envelope-builder/README.md) contains the SwiftUI editor, PDF export, and loading guides.
- [Printing module](et8550-printing/README.md) contains the reusable Swift library, CLI, and calibration recorder.

Run `swift test --package-path card-envelope-builder` and `swift test --package-path et8550-printing`. The tests use fictional artwork and simulated printers. The app and CLI use macOS frameworks and CUPS, with no third-party packages.

## License

[MIT](LICENSE)
