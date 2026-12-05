# Aladdin development example

[Aladdin-Dev-Example.qxw](Aladdin-Dev-Example.qxw) demonstrates the workspace's construction in five successive commits. It is a **reconstructed December 3, 2026 example**, not the current deployment workspace or a set of original historical backups. The operational `Aladdin.qxw` and deployment scripts at the repository root are preserved.

## Five stages

| Stage | What the commit adds |
| --- | --- |
| 1. Fixtures | Two physical fixtures, at DMX addresses 1 and 33, and the Universe 1 USB output patch |
| 2. Scenes | Ten lighting scenes, including Blackout |
| 3. Chaser | Function 12 with all 34 ordered cues, notes, and saved timings |
| 4. Basic console | Cue-list widget, Blackout and NEXT CUE buttons, shortcuts, and native Loopback trigger wiring |
| 5. Custom code | Label 3 containing CSS for the web display and JavaScript for automatic scrolling |

The single-channel internal trigger fixture (ID 2) and scene (ID 13) appear in stage 4 because they implement NEXT CUE, rather than a stage light.

Inspect the example's history on GitHub, or locally:

```sh
git log --reverse --oneline -- docs/Aladdin-Dev-Example.qxw
git show <commit-sha>:docs/Aladdin-Dev-Example.qxw
```

## Native controls

NEXT CUE is a QLC+ Flash button (widget 2) that runs scene 13. That scene sets internal fixture 2's channel to 255. Universe 2's Loopback input/output connects it to the cue list's Next input. Releasing Flash returns the trigger to zero. The intended behavior is one advance per tap.

Toggle Blackout (widget 0) uses the native Blackout action. The cue-list widget is ID 1 and refers to chaser 12. Its native keyboard mappings are Space for Next and Backspace for Previous.

## Custom web display

Five display changes use CSS:

- Larger cue text.
- Larger button labels.
- A cue list that fills the available browser width.
- Hidden Fade In, Fade Out, and Duration columns; saved timing values are retained.
- Fixed navigation and action-button positions, with a separate scrolling table.

The CSS also makes the table header sticky and hides the cue-list side-fader panel. It leaves room for the separate grand master.

JavaScript wraps QLC+'s `setCueIndex()`, calling the original function first. When cue list 1 changes, it checks whether the active row fits inside the scrollable table area, allowing for the sticky header. It adjusts that container's `scrollTop` only if needed. It does not send playback commands. Manual scrolling is retained between cue changes, stop notifications are ignored, and rapid changes share one animation-frame callback.

## Where the code lives

The custom code is embedded as `<style>…</style><script>…</script>` in **Label ID 3's caption**. The label is 1×1 pixel at X=479, Y=639 on the native 480×640 console. QLC+ 4.14.1's web renderer includes the caption as HTML; this is a version-dependent workaround, not an official auto-scroll setting.

In Virtual Console Design mode, select the tiny label and use Rename to inspect or copy the caption. For a more readable decoded view:

```python
import xml.etree.ElementTree as ET

root = ET.parse("docs/Aladdin-Dev-Example.qxw")
ns = {"q": "http://www.qlcplus.org/Workspace"}
label = root.find("q:VirtualConsole/q:Frame/q:Label[@ID='3']", ns)
print(label.get("Caption"))
```

Resizing the native editor or moving the label should not affect the custom logic. Deleting the label, modifying its caption, or recreating widgets with new IDs can break the customization. Important web IDs include `cueTable1`, `play1`, `stop1`, `prev1`, `next1`, and `lbl3`. Browser globals `setCueIndex` and `cueListsIndices` must remain available.

## Loading and validation

Load the example in QLC+ or through the web interface's **Load project** button, then refresh other connected browser tabs. This changes the running project; it does not itself guarantee replacement of the file opened at startup. The customization does not require Android settings, Pi settings, or installed QLC+ files to change.

The file's creator version is QLC+ 4.14.4; the Pi web interface in the user's photos was 4.14.1. The user confirmed the enlarged display, then reported missing navigation buttons; the final CSS reserves a separate row for those buttons. Auto-scroll logic was tested with simulated cue updates and geometry, including forward/backward movement, long rows, stop, repeated notifications, and manual browsing. XML references were validated for every stage.

The final example is byte-identical to the completed December 3 workspace. Actual DMX output, touch press/release behavior, and the navigation/scrolling revisions still require a real setup check; automated logic checks do not establish hardware success.

## Implementation references

- [QLC+ 4.14.1 web renderer](https://github.com/mcallegari/qlcplus/blob/QLC%2B_4.14.1/webaccess/src/webaccess.cpp)
- [QLC+ browser cue logic](https://github.com/mcallegari/qlcplus/blob/QLC%2B_4.14.1/webaccess/res/virtualconsole.js)
