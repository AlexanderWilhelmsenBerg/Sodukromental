# Phase 4 · Buildings the residents can use

On the 7×7 board, follow a resident carrying the A from a notice. The gray A stays readable. At the wood lodge the resident sets down the letter and cuts it. A hauler takes the timber to a house by the keypad. When the final roof piece lands, the house opens. That evening a resident walks up to the same doorstep and the sleeping window lights. A player should be able to follow that story with the jobs menu closed.

The Phase 4 art pack supplies the building sprites for this scene. The 0.2.2 APK still uses its earlier habitat painter. Phase 4 takes the outstanding colony and Library behavior specified in Phase 3 through integration and Android debug testing. [Implementation plan](phase-4-delivery-plan.md) · [Colony behavior and balance](phase-3-living-colony.md) · [Resident decisions](phase-3-creature-decisions.md)

## Village buildings

![Pixel atlas of the village buildings and their construction stages](evidence/phase4-building-atlas.png)

Every row of the inventory has an authored foundation, frame and completed appearance. Both houses satisfy the same House recipe and grant the same two beds. Scenery with an open front has an approach point where an enclosed building has a doorstep.

| Building | What identifies it at phone size | What a resident does there |
| --- | --- | --- |
| Nest | Low woven shelter with a round opening | An unassigned sleeper curls up here. The early builder can use a portable cutting block before the lodge opens. |
| Copper-roof house | Pitched copper roof and a sleeping window | The resident arrives at the doorstep, enters and settles. |
| Moss-roof house | Low green roof and a different doorway and window arrangement | Offers the same sleep interaction from a visibly different silhouette. |
| Wood lodge | Cutting block, a beam rack and stacked timber | The cutter grips, saws and hands over one prepared load. |
| Storehouse | Wide loading bay and projecting hoist | A worker unloads at the bay. A raised crate marks a transfer. |
| Workshop | Twin chimneys and a recessed workbench | A resident brings a job to the bench and works under the awning. |
| Village center | Canopy, benches and open square | Two walkers meet and can leave by different paths. |
| Water tower | Elevated tank, gauge and tap | A thirsty resident approaches the tap. A full cup spends one existing water reservation. |
| Meeting hall | Wide assembly building and public entrance | Workers gather to complete an order. |
| Practice site | Low fitting rail with sample timber | An apprentice takes a turn at the rail. |
| Memorial | A monument with a separate approach | A resident can visit the keepsake after the dedication. |

The core sheet uses eleven distinct finished silhouettes on a 48 × 48 native-pixel grid. The accompanying manifest locates each stage, door or entrance, footprint, foreground cover, job and construction socket. The art source is available to adjust a roof or doorway and rebuild the atlas. [Core sprite sheet](../assets/colony/buildings/core.png) · [Core manifest](../assets/colony/buildings/buildings.json) · [Native drawing source](../tools/art/draw_core_buildings.py)

The first pack supplies one base silhouette per public building. During C2, add a second structural treatment for the lodge, storehouse and tower. Use a covered side rack versus an open cutting yard, a covered loading bay versus an open hoist, and a roofed versus an exposed tank. Make each variant readable in silhouette beside its base. Give changed doors and stations their own anchors. Capture two seeds at the same progression so a reviewer can see the differences with color disabled.

## Town and civilization landmarks

![The market archive, guild dyehouse, canal cistern and hilltop observatory at three times their native size on a dark background](evidence/phase4-civic.png)

Four finished appearances use the existing expedition ornament projects. Night Market gets an archive with a tablet rack, Kiln Quarter a dyehouse with a copper vat, Canal Crossings a cistern, and Hilltop Workshop an observatory. Residents can visit the doorway, inspect the rack, pause by the spout, or look up at the telescope. Keep the **Drinking** action and the moving stream on a working water source. Visiting a civic ornament is leisure. Each ornament retains its current cost of one support and one ring, with no new production or prestige multiplier.

For construction use the core foundation and frame referenced by each civic entry. Align stages by their ground pivots. Reserve space for the union of their visible footprints and the final public approach before the surveyor commits. The support installs the frame and the ring completes the ornament. Use the civic entry’s own support and ring sockets while borrowing its foundation and frame images. An old completed ornament resolves from its existing project ID when its save is opened. [Civic sheet](../assets/colony/buildings/civic.png) · [Civic manifest](../assets/colony/buildings/civic.json) · [Original illustration](../tools/art/source/civic-buildings.png) · [Expedition projects and recipes](../lib/campaign.dart)

## Building and animating at the selected site

- **Place the building in the colony world.** Survey a reachable site clear of Sudoku digits, clue lines, text, controls, insets and the current drag path. Reserve the footprint, a free approach and an exit onto a path. Try free space near the objective, alongside the board or below the keypad. Continue down the scrollable world if a building cannot fit. Draw at the selected site even when the management entry is offscreen. Weather uses viewport coordinates. Sites and workers use world coordinates.
- **Give a village a recognizable layout.** Use a run seed to choose compatible sites, paths, house silhouettes and details. Favor a different house silhouette for a nearby second home when space allows. Vary neighbors, roof profiles, signs of occupancy and the path to a worksite. Save the chosen variant, site ID, nearby landmark and access side. On reflow, move the site and its owned cargo/anchors together to the nearest reachable location. An art replacement needs a versioned ID mapping. The next load restores the same village.
- **Build in material order.** Survey pegs mark the footprint. Show the foundation at acceptance, a frame on the first fitted structural load and the finished sprite on the final committed load. Keep installed sockets visible between those milestones. A one-load practice site can advance straight from foundation to finished on its one receipt. The Phase 3 construction ledger owns the source ID, worker, stage, inventory and benefits. Drawing the final frame, replaying a cut or closing a window never issues a resource.
- **Put the worker and the tool in the right place.** Anchor the worker's feet to reachable ground, then align its hands, carried item or prop to the named work point. Draw the foundation and building, sort bodies by their feet relative to cover, and put active equipment on its declared layer. Keep one body per resident and one visible copy of a load. Display a lift, cut, hoist, pour or sleep cue when the matching job is active. Drive any variable fill, occupied bed or stored bundle from saved state. Under reduced motion use the declared still and preserve the same job status in the accessible roster. [Work strips](../assets/colony/buildings/work.png) · [Work manifest](../assets/colony/buildings/work.json)
- **Render at whole-pixel scales.** Read each sheet's own frame dimensions and local anchors. Snap the device-space origin and use nearest-neighbor sampling. Choose an integer magnification that fits the protected space. If a taller building cannot fit, choose another site or scroll position. Keep roofs, windows and workstations visible by silhouette and light/dark value on both supported themes. A color change alone cannot communicate construction, occupancy or thirst.

The work sheet includes six strips with 25 drawings in total. It covers the lodge saw, storehouse hoist, tower pour, sleeping windows for both houses and survey pegs. Each clip names its frame timings and a reduced-motion still. [Work preview](evidence/phase4-buildings-at-work.gif)

## Acceptance on the Android debug build

| Check | Evidence required |
| --- | --- |
| Art packaging | Validate all frame bounds, footprints, pivots, attach points and stage references. Check for an empty tile, duplicate finished silhouettes, clipped edges and neighboring-frame bleed. Load the packaged images in airplane mode. |
| Letter to home | Record the opening journey on the normal 7×7 screen. Express the exact recipe as one roof, three supports, one ring and one beam. Show the gray source, lodge cut, delivery, installed socket, two earned beds and a resident entering at the correct door. Pause or cold-restart mid-carry and complete the same receipt once. |
| Variety and reachability | Restore one seed twice, then compare two more. Show different roof profiles and site/path layouts, including two separated areas outside the former habitat. At 320, 375, 414 and 768 dp and 200% text, verify visitors reach the approach and a tap or drag through the scenery still lands on its Sudoku target. |
| Readability and motion | On the same seeded worksite capture rest, activity and the reduced-motion still. With names hidden, ask the tester to point out where to sleep, cut timber, store it and drink. If a tester mistakes a lodge for a cottage or a drinking station for an ornament, record the confused pair and revise the distinguishing prop. |
| Late game and saves | Open all four expedition ornaments from completed projects, compare their silhouettes, and retain their saved identity across resize and restart. Prestige with a kept companion and verify that a new run chooses a new plan while the resident retains only its specified memories. |

The art files and previews are available for review now. Screen integration, device captures, collision checks at large text and the debug APK are deliverables of the implementation plan.
