# Hosting surfaces

The Swift host guide continues after `hosting`: host text layouts and native fonts, editable document text, hosted glass and glass groups, several ScrollViews in one view, rendered-text find, the visible-rect hook, elastic tab selection, gradient spaces, row thumbnails and contextual ink.

[Host text](#host-text) · [Editable document text](#editable-document-text) · [Glass](#glass) · [Other host hooks](#other-host-hooks) · [TextKit 1 editor](hosting-editor.md) · [Layer hosts and windows](hosting-windows.md)

## Host text

### Host text layouts

**Host text.** With app trust supplied to the text system, a single span record can name a pre-shaped layout, for example `Text(spans: [["text": "Fallback", "host": "chat/message", "gen": 42]])`. Supply the final glyph origins with the pen offset, focus offset, the 4-point upward shift for big emoji, cutout shifts, and RTL quote shifts already included.
Register with `LoomHostText.shared.register` using the palette of the LoomView that draws the text (`loomView.theme.identity`). Always push `gen` with the host span record. Use the generation returned by `register` so Loom processes the push even when every other field is identical.
If `LoomHostTextLayout.init` returns `nil`, for example after an edit adds custom emoji, register a layout with `supported: false` and push its `gen`, or unregister the id and push a span without `host`. Leaving the old registration in place keeps its generation on screen.
On a palette switch, re-register every host id for the new palette before assigning the theme, with no layout pass between registration and theme assignment. Missing, unsupported or evicted registrations, layouts for a different palette, and trust below `.app` use the span's fallback text.

### Host text from spans

For a pre-shaped layout or measurement, pass the same data as document spans: a `LoomRichText` (text and `LoomRun` ranges), a base `FontSpec` and a base `ColorRef`.
- The cache key includes `LoomTextRequest.lineMode`. Use `.standard` for normal text, `.compact` for an unadjusted baseline with first-run direction and word wrapping before truncation,
  `.singleLine` for one unadjusted line across newlines, and `.textView` to measure paragraphs alongside editable text. On macOS, `LoomCoreTextBackend.coreLayout` accepts a native base font and ink for platform bindings.
  A native font preserves the layout's immutable selection source. Reuse the layout's lines for display.
- `TextSystem.shapeSpans(text, font:, color:, theme:, maxWidth:, alignment:, lineLimit:)` shapes the spans into a `LoomHostTextLayout` stamped with `theme.identity`. Colours resolve through the theme: tokens (`"accent"`), hex and `light|dark` pairs.
- `registry.publish(id, spans:, font:, theme:, maxWidth:, lineLimit:)` uses `shapeSpans` to register a document's span layout (fixed colours unless `fixedColors: false`). It returns its `size` and hosted `spans` without building an attributed string in the host. Empty spans unregister the id.
- A run's `weight`, `size`, `italic`, `mono`, `rounded` and `code` change its font, and `strike` strikes it through. `link` collects the link (in the `link` colour unless the run has one), and `emoji` leaves a clear placeholder whose rect goes to the layout's `emojis`.
- Standard multiline layouts support `quote`, including a header, icon, header link and several styled runs in one block. The document and the host use the same line breaking and quote painter. Other line modes fall back for quotes.
- Runs with a `background`, `image`, `spoiler`, `underline`, `badge` or `block` return `nil`; pass those spans to the document instead.
- `LoomTextMetrics.width(text, font:, trailingWhitespace:)` is the typographic width of one line. `hostSize(text, font:, maxWidth:, lineLimit:)` is the size of the host layout `shapeSpans` would make, and `lineFrames(text, font:, width:, lineLimit:)` the line frames of a wrapped paragraph.
- For exact native measurements use `drawingSize(text, font:)` and `containerSize(text, font:, width:)` (macOS: `NSAttributedString.size()` and the text container's used rect with 5 pt line padding). `lineHeight(font)` and `singleLineHeight(font)` give host-text line metrics.
- A `FontSpec` with a `size` and no `style` uses fonts installed with `LoomTextMetrics.setHostFonts { size, weight in … }` (Telegram installs its font family there), defaulting to the system font. A `style` resolves through the supplied theme, defaulting to light.
  A theme's `fontFamily` (`LoomFontFamily(id:font:digits:)`, compared by `id`) supplies the face for styled and `digits` text. Without one, or for `monospaced`, the theme uses the system font. Changing the family changes theme identity and triggers layout.
- `setHostFonts` changes `fontsRevision`. Key cached measurements by spec and revision. A document's `text.measure` and `text.size` use the fonts it renders with.

### Selections across spans

`view.selectedSpans` returns the selected part of one rich Text element, including links, quotes and inline emoji, for document spans and layouts shaped from spans. Each run is clipped to the selection and rebased to the start of its string. Hosts can also use `rich.slice(range)` with UTF-16 offsets. Empty ranges, out-of-bounds offsets and ranges that split a character return nil.

`view.textLink(at: point)` returns the element, target and hit line fragment in view coordinates, including linked quote headers. Native paragraphs and document spans use the same hit regions.
Set `view.textMenu` to receive the selected `spans`, `selectionRange` and text. A secondary click on a selected action opens the selection menu. Outside the selection the action receives its usual menu event.

### Host text actions

`layout.withActions([...])` attaches actions to a host layout: `LoomHostTextAction(range:id:payload:cursor:label:)` for a range such as a mention, `LoomHostTextAction(rect:id:payload:cursor:label:)` for a hotspot such as a code block's copy area.
A range takes its glyph rects, a hotspot a rect in the layout's coordinates inside the `Text` frame. `payload` is any Loom value, `cursor` a `cursor()` name (default `pointingHand`), `label` the accessibility label (a range defaults to its text).
Actions are live only under a view with `onTextAction` (the `input` topic). The pointer shows the action's cursor, even over a host `pointerCursor`. A click runs `tap` unless it made a selection, hovering runs `enter` and `exit`, and a right-click runs `menu` with `menuEvent` set.
Each action is an accessibility link whose press and show-menu run `tap` and `menu`. A host that filters clicks with `allowsHitTest` asks `loomView.textAction(at:)` for the id, payload, frame and cursor under a point.
Spoilers need no action: `loomView.concealsSpoiler(at:)` tells such a host whether a still concealed spoiler is under a point, and a revealed one is plain text again.
`layout.withSelectionGeometry(_:)` sets per-line drag and selection paint offsets, such as the inset of a right-to-left line in a quote, without a drawing decoration.

### Connected text backgrounds and raster images

For exact parity with a document span carrying `block: true`, pass its padded, overlapping lines in text order to `LoomSelectionShape.fillBlock(_:color:outerRadius:innerRadius:in:)`. It composites the fill once, even when translucent.

`LoomRaster.image(in: frame, scale: scale) { context in … }` draws in the frame's original coordinates, y down by default, with transparent pixels and an optional RGB space. The engine checks its bitmap limits before allocating or calling the closure. Use it for trusted drawing outside a frame commit. For document content use `view.renderedImage(ofElement: id, scale: scale)`.

### Native fonts

A host can register exact AppKit fonts for named text styles through `LoomTheme.nativeFonts`. A matching style at its registered size uses the native font and standard-resolution smoothing. Other styles and sizes keep regular Loom font resolution.

On Linux and Windows LoomDesktop draws such a style with the size, weight, design and family of its font, and `LoomFont.named` answers a fixed-pitch name (Menlo, Courier, Mono) with the fixed-pitch font of the system.

## Editable document text

### Document text input

A `LoomView` made with `trust: .app, usesContextInk: true` can host an editor without a native text view. Set `documentTextInput` to an object that conforms to `LoomDocumentTextInput`.
The view then becomes the `NSTextInputClient` and the Services requestor, and routes keys, editing commands, drags and VoiceOver (`textArea` role, value, selection, lines) to it.
Edit menu actions reach it through the responder chain: cut, copy, paste, Paste and Match Style, delete, undo, redo, select all, the spelling panel and the spelling and substitution toggles; `validateItem` can set a menu item's state.
The property is weak: the host keeps the editor alive. The editor paints with `setContextualPaint(_:)` or `setContextualPaint(_:invalidating:)`, which do nothing on a view without context ink.
- **Ranges** are UTF-16 offsets. `rect(for:)` and `accessibilityRect(for:)` return view coordinates; the view converts them to the screen for the input method's candidate window.
- **Marked text.** `mark` replaces the marked range (or the selection) and selects inside it; an empty string cancels the composition. The view calls `unmark()` when it resigns first responder.
- **Drags.** The view registers `draggedTypes` and asks `dragOperation` and `performDrop` before its document's drop targets; `nil` means the input does not take the drag.

The stock editors, for the Mac and for Linux and Windows, have [their own page](hosting-editor.md).

## Glass

### Hosted glass

- **Hosted glass.** When the host sets `LoomUIContext.makeGlass`, the glass is the host's native glass view: its layer sits first in the view's own layer, so the children draw above it and the view's clip, mask, opacity, transform, scrolling and animations carry it, while the view stays a subview of the LoomView hidden from hit testing (real window, key state and appearance).
  The native view decides the glass modes (for example liquid glass, a blur fallback, a solid fill). Without a glass factory (for example in tests) the glass is cloned Core Animation layers of an `NSGlassEffectView` (or a 20 pt backdrop blur before macOS 26). It is stored as a `backdrop` record.

### glassGroup rules

`glassGroup(spacing: 0)` hosts the `.glass` views under the view in one shared glass container (the host's `LoomUIContext.makeGlassGroup`, for example an `NSGlassEffectContainerView` with liquid glass): one backdrop pass for all of them instead of one per glass, as Apple recommends for many glass shapes,
and the members' effect views sit in the container instead of a host view each. Hosts without `LoomUIContext.makeGlassGroup` ignore groups.
- The container's layer is first in the view's own layer, so every member draws below everything inside the view.
- A member joins only when it is not `clip:`, not masked, not `interactive`, and has no hidden, faded, transformed (beyond translation), clipping, masked or animating layer between it and the group.
- `spacing: 0` keeps the look of separate glass: shapes never blend. A member that overlaps an earlier one (closer than 0.5) goes to a second container above the first (up to three), so glass drawn over other glass (a price pill on a glass card) stays above it, and a member under earlier content of the group stays standalone.
- A `pressScale` on an ancestor springs the pooled glass about the pressed view's centre over 0.3 s while its frame stays put.

`glassGroup(spacing: 5)` is the blending mode for any positive spacing. Nearby shapes blend and overlapping shapes can merge into one. Eligible descendants share one container above the group's own hosted glass and paint layers and below its children. The nearest enclosing group owns the membership. Loom visits a nested group's children separately.
The shared container stacks members in document order, in Liquid Glass and in the blur fallback, so order overlapping members in the document the way they should stack.
- A member declares `glass`. A member and each intervening element must be free of clipping (including clipping corner shapes and glass `clip: true`), masks (including `mask: group` and `maskContent`), shaders, opacity below 1, opacity or transform keyframes, scale, rotation, matrix transforms, anchors and cube transforms. Layout translation with offsets is allowed.
  Interactive glass can join the group. Glass descendants of an interactive member stay standalone and follow their ancestor's press. An intervening non-interactive glass ancestor is allowed when it is also a member of the same group.
- Declared backgrounds (including clear), gradients, shimmer, wallpaper, non-glass backdrops or materials, blur, blend modes, borders, dashed strokes, shadows, hover or press backgrounds, rasterization, particles, replication, paths, raised routing and physics exclude an element and its descendants. Background, blur and shadow opacity keyframes also exclude them.
  Scrolls, lists and pagers also exclude them. Rect, circle, divider, image and SVG elements block their descendants. A document with an active transform composer uses standalone glass for positive-spacing groups.
- Transient animations, press feedback, and theme refresh preserve blending membership. A press leaves placement unchanged. Both kinds of group apply ancestor `pressScale` to the member's glass as a transform.
  Retiring and exiting members leave the container immediately even if their content animates out, unless the member's glass says `fadesOut: true`: then it stays in the container, out of membership, placement and presses, fades with its exit (`transition("|fade/0.2")`, the view's own fade, or the update's animation) and leaves when the fade ends.
  A render during a spacing-zero press can still move a member back to standalone glass under the spacing-zero animation eligibility rules.
- Coincident native shapes with ambiguous layer matches keep local control feedback and skip the pooled glass transform. A shape that joins mid-press starts unpressed. An appearance replacement replays the held press when the new ghost resolves to a native layer.
  Placement while held retains the current press transform until the next press event, which uses the held frame and anchor if a delayed placement is pending.
- Placement in blending groups uses group coordinates aligned to whole device pixels. A joining member starts at the displayed position and bounds and follows an active geometry animation on the member or an ancestor below the group. Joining ignores running transform animations. Later geometry changes follow a newly started position or bounds curve, including its delay.
  An animated `.offset` translation goes through `renderMotion` and places the glass immediately at the model frame. An interrupted placement restarts at the displayed glass frame. Structural row motion, additive residuals, and non-unit layer or animation speeds use immediate placement.
  When multiple eligible geometry curves run together, the placement uses the one with the latest end time.
- A placement that follows a Core Animation spring uses the cubic Bézier (0.5, 1.133, 1, 1) over the spring response `2π·sqrt(mass/stiffness)`. Non-merging mode always uses 0.22 s ease-out for animated placements.
- A host can press a member's glass directly with `LoomView.pressGlass(id:transform:motion:)`, so child controls keep their own press feedback.

### Several ScrollViews in one view

`firstScroll()`, `scrollPosition()`, `setScrollPosition(_:)` and `setScrollInsets(top:bottom:)` act on the first vertical ScrollView in document order. A document with several (the tabs of a `Pager`, a list and a side panel) gives each an `.id` and reaches it by that id.
- `scrollElement(id:)` finds the vertical ScrollView with that id (or nil); the answer is cached until the document adds or removes a ScrollView or changes its id. `scroll(id:toOffset:animated:)` moves it; `scroll(_:toOffset:animated:)` takes the element.
- `scrollPosition(of:)` and `scrollPosition(id:)` read the first visible row key and its offset; `setScrollPosition(_:in:)` and `setScrollPosition(_:inScrollWithID:)` hold it for that ScrollView only, so rows merged above one list keep its place while another list holds its own. The hold ends when that ScrollView is scrolled by the user or by `scroll(…)`.
- `.contentInsets(top:bottom:)` and `.scrollerInsets(top:bottom:)` on a ScrollView inset it from the document (the `lists` topic); a ScrollView with its own `.contentInsets` ignores `setScrollInsets`, which still applies to the first ScrollView without them.
- `addScrollObserver` and `addLiveScrollObserver` report every ScrollView; compare `element.style.id` to pick yours.
- `nativesFollowAncestorScale = true` makes hosted natives follow a static `.scale` of an ancestor (a pinch that scales a page): a native, or the media container of a ScrollView, is placed at its unscaled frame and gets a layer transform equal to the scale about the ancestor's anchor, so its pixels scale instead of its frame.
  A scale of a view between a native and its ScrollView is not followed. Off by default.

## Other host hooks

### Rendered-text find

All find APIs run on the main thread. `LoomView.renderedTextSnapshot(maximumGlyphs:)` reads the renderer without layout. The immutable snapshot contains separate UTF-16 `segments`, a `generation`, and `omissions`; `isComplete` is false when content is not realized, work exceeds the glyph budget, or a rendering mode is not supported.
An incomplete snapshot is not a whole-document result.

`snapshot.matches(query)` searches each segment, literal and case-insensitive. Hidden ancestors, transparent runs, concealed spoilers, inline replacements, clipped-away glyphs and truncation tokens are excluded. Glyph clusters keep ligatures, composed characters and bidirectional runs.
Scroll clipping affects `view.rects(for: match)` rather than the searchable text of a rendered row. Rectangles use the view's flipped coordinates, clipped to its viewport. Custom host text, masks, rounded clipping, shader text and animated text modes can produce `unsupportedContent`; the raw string is not searched.

`setFindHighlights(_:selected:color:selectedColor:)` and `clearFindHighlights()` manage an independent overlay, limited to the viewport on the Mac. They never alter selection or copy state. `reveal(match)` scrolls to the match. A new snapshot replaces the previous generation and clears its highlights.
Rendering, scrolling, text replacement, recycling, theme changes and spoiler revelation invalidate snapshots; `isCurrent(snapshot)` and result operations reject stale IDs. `onRenderedTextInvalidated` coalesces notifications onto the next main-queue turn. Rebuild the snapshot and overlays there; never cache rectangles across updates.
On Linux and Windows old marks stay on unchanged text until that call returns, and a pinned header is found at its place in the list. A custom `LoomViewSurface` needs `textMeasurer`, `placedText`, `revealsText` and `highlight`.

For an app-trusted lazy vertical list, `makeTextSearch(in:query:projection:)` starts a `LoomLazyTextSearch`. Call `advance(maximumRows:)` on successive main-queue turns, or `cancel()`. Each batch stops after at most 64 rows and checks an 8 ms deadline between rows. Each row has a 2,048-element limit; a search has a 1,048,576-glyph and 16,384-result limit.
A single row is not preempted during layout. `status` distinguishes `searching`, `complete`, `incomplete`, `invalidated` and `cancelled`; only `complete` is a whole-list result.

The search projects one row at a time through the production runtime, layout and renderer and retains only logical matches. With `onRenderedTextInvalidated` set, the view keeps the read texts, at most 1,048,576 letters, for the next search. It does not activate sources, actions, native controls, live host libraries or row-resource bindings.
`LoomTextFindProjection` supplies read-only localization, pure-function and image lookups; they must be deterministic and side-effect-free, and return nil for unsupported requests. No live host callback is inherited. Resource-bound rows, unsupported controls or effects and exhausted budgets yield `incomplete`.
Nested horizontal tables and fixed-frame media slots are supported; hosted native text is not searched. A revealed spoiler is copied only from a matching live text; recycled spoilers remain concealed.

While a lazy search is alive, only the row containing ordinary selection is protected from recycling. Cancellation, invalidation and deallocation release that protection. Hidden host views, interaction-hidden content, inactive fit alternatives and lists inside pagers are rejected.
Logical matches survive viewport recycling, not relevant content, width, theme, row reordering or reveal-state changes. `search.reveal(match)` realizes and validates the selected row before returning a fresh rendered match. `search.renderedMatch(_:in:)` maps a logical result to a current snapshot without realizing it.
A replacement search's `match(at:)` finds the row, text path and UTF-16 range of an opaque `location(of:)` again. It returns nil when the text changed or disappeared.

### Visible rect

`LoomView.onVisibleRectChange = { rect in … }` reports the view's `visibleRect` whenever it changes while the view is in a window: live and programmatic scrolls of every enclosing `NSClipView` (bounds), frame changes of the view and every ancestor (a row moving inside its table), deduplicated, and once when set or attached.
A host that culls content to what is on screen uses it instead of observing `NSClipView` notifications itself; nil stops observing, and leaving the window stops reports.

### Elastic tab selection

On macOS, Linux and Windows a host that installs `LoomTabGroup` can opt a document into elastic selection with `meta tabGroupElasticSelection = true`, beside `tabGroup` and `tabGroupState`. It is off by default and changes no other group.

The group stretches with the pointer only while its state has `reorder: false` and Reduce Motion is off. Press and release use the glass lift springs. Dragging follows both axes, also below the selection threshold and beyond the first or last tab.
The lifted lens adds one-third of the container's translation in each axis, compensated for its scale; tab slots and selection targets do not move in layout coordinates.
Under a lens that Loom draws itself (Metal, GPUI) a group with `reorder: true` stretches too until a tab is picked up, the bar follows from 0.45 s after the press, and the lens leans past the end tabs instead.

Release and animated cancellation spring back. Nonanimated cancellation, selection replacement, item or size changes, hiding, detachment and accessibility display changes reset at once.
It works with native or fallback lenses and does not require `glass(interactive: true)`.

### Gradient spaces

`gradient(space:"name", samples: 8)` fills the element with a vertical gradient whose colours the host gives in its own coordinates.
`LoomView.setGradientSpace("name", offset:, color:)` registers a function from a y in the host's space to a colour, and the element's `samples` colours (2 to 64) are that function at `offset + top + height * i / (samples - 1)`, where `top` is the element's top in the LoomView, evenly spaced from top to bottom.
`sampleAt: y` fills the element with one colour, the function at `offset + top + y`: a control laid over a gradient takes the colour under a point of its own, such as its label's centre, without a host-side space per control.
`setGradientSpaceOffset("name", offset)` moves the space (call it on every scroll step of a host table) and resamples only the bound gradients, without a document update or render; a render resamples the gradients whose element moved or resized, and `removeGradientSpace("name")` clears them. Without a registered space the element is clear.
The view keeps the function, so capture the host weakly. Scrolls inside the document do not resample.

### Row thumbnails

- `mask("row")` marks a row container. While a coloured `mask("thumb")` icon is inside it, the element renders as one masked group over the nearest ancestor background, 1 pt deeper than its frame, and the icon is a 16-bit bitmap in the window's colour space, so Core Animation dithers it like a native row thumbnail.
  In an sRGB window nothing is dithered, so the icon stays 8-bit and the row is not grouped; otherwise it costs nothing.
- A `LoomImageSource` image gets the same treatment when the source returns true from `drawsRowThumbInWindowSpace(name)` (default false), so a host source delivers plain images and the engine converts them; the conversion follows window colour-space changes.

### Contextual ink

`LoomView(…, trust: .app, usesContextInk: true)` and `LoomContextInk(document:)` draw a small document straight into the host's `CGContext` (inside `draw(_:)`) instead of building layers, in Loom's top-down coordinates.
- Drawn: backgrounds, rounded and per-corner borders, `Circle`, clips, `Path`, `Text` (one line of plain text, measured and drawn with the same text system as `LoomView`, so stacks place its neighbours without host-supplied sizes;
  `LoomContextInk.prepare(…, fonts:)` overrides theme fonts by style name, as `LoomTheme.nativeFonts` does) and `gradient` (linear by `angle` or `start`/`end`, and `radial`, with `stops`).
- In context ink, a solid Circle or Rect with `.blend("destinationOut")` punches out earlier paint using its fill alpha. Use this on an isolated bitmap when the cut must cross overlapping fills.
- Pass a dictionary of decoded frames to `prepare(state:size:theme:images:)`. An `Image` or image mask can refer to a key for the current render without entering the shared icon cache. Reusing a name for another frame replaces it.
- For intrinsic artwork, pass `CGFloat.infinity` on each unconstrained axis to `LoomContextInk.prepare`. Read `size` or call `renderedImage(scale:colorSpace:)` for a bounded bitmap. In context ink, `.lineLimit(1)` uses the whole-point single-line box, baseline and truncation of `TextSystem.prepareSingleLine` and honours `.textAlign`.
  `.smoothFonts()` preserves Retina font smoothing, including for colour glyphs.
- Masks: `mask { views }` by the subtree's alpha (a gradient `Rect` fades text out), `mask("circle")`, `mask("capsule")`, `mask(path:)` and `mask(image:)`.
- `Image` from theme images or SF Symbols in every content mode but slicing, with `tint` and `cornerRadius`; a name only a `LoomImageSource` handles draws nothing.
- `geometry(of:)` on prepared context ink returns a named element’s layout frame in document coordinates, before transforms, and its four corner radii. Use a named spacer for the stretch region of an image.
- `rotation(degrees)` and `scale(x:y:)` transform an element about its `anchor` (the centre by default), as the layer renderer does. The document runs with the standard libraries, so `text.measure` and `text.size` work.
- `shadow` draws as in layers, except with `clip`, `mask` or unequal corners, or on a transparent container.
- `draw` returns false and draws nothing for anything else: other shadows, opacity, 3D and matrix transforms, shaders, conic, shimmer, wallpaper or `space` gradients, row masks, sliced images or checkmarks.
- `draw(in:dirtyRect:)` draws only into the current `NSGraphicsContext`'s `CGContext` and returns false for any other context.
  For a bare context (a layer's `draw(in:)`, a bitmap context, a host text decoration) call `draw(in: context, dirtyRect: rect, flipped: isFlipped)` on `LoomContextInk` or `LoomContextPaint`: it installs an `NSGraphicsContext` for the duration of the draw, so AppKit fills and text land in that context.
  Pass `flipped: true` when the context's CTM already runs top-down (as in a flipped view or a layer with `isGeometryFlipped`); the CTM itself is left to the caller.

Use `LoomDocumentLayer` to mount a layer and call `draw(in:)` directly. Assign a `LoomLayerHost` to `host`. The layer holds the live subtree. Explicit drawing renders it into a top-left context.
For image-only APIs use `LoomLayerSnapshot.image(of: host)` at the host's backing scale. Set `sizesToFit` before the first update for intrinsic artwork sizing.

Use `view.artworkImage(source:scale:)` for a bitmap of a named, laid-out element at the display scale. It renders the element and its descendants in isolation, including single-line text kerning. Put zero opacity on an enclosing stack to keep a source offscreen. Unsupported paint operations or out-of-range allocations return nil.

For attributed attachments, pass `labels:` to context ink preparation. The keys are the IDs of explicitly sized `Text` elements. The host supplies the already shaped string and the document provides the frame, clipping and foreground color. `attachmentImage()` snapshots the prepared drawing commands for TextKit and leaves the runtime free for another layout.
