# Read to Draw
A family reading plugin for KOReader. Read a set number of pages to earn drawing time in Ink Away. The default is 10 pages for 15 minutes of drawing, with at least 10 seconds on each counted page.

## Install
Install and enable Ink Away first. Download `readtodraw.koplugin.zip` from Releases, unzip it and copy the enclosed folder to KOReader's plugins directory. On a Kobo this is usually `.adds/koreader/plugins/`. Restart KOReader and open **Tools → Read to Draw → Parent settings** to choose your PIN.

## Use
Set the page goal, drawing minutes and minimum seconds per page. Children can check their progress under **Tools → Read to Draw**. Choose **Turn Read to Draw off** for unrestricted drawing until a parent turns it back on. Page progress and earned minutes are kept. A parent can also pause the rule for 30 minutes, an hour, or until a chosen local time. Remaining drawing time is preserved during sleep and during a parent pause. The rule applies to the standalone Ink Away canvas and its library. Book annotations and in-book notes remain available.

## Compatibility
The canvas entry point was checked against Ink Away 4.8.0. Simulated checks passed. Physical Kobo testing is pending. For a quick check, choose one page, two seconds per page and one minute of drawing. Confirm your sketch saves at expiry and reopens after you earn more time.

The PIN controls this plugin's settings. Someone who can change KOReader plugins can disable it. See [the setup guide](START-HERE.txt) for reset and removal instructions.
