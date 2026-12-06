# Ridgeline — ride experience design

## The five-second decision

Midway through a hard interval, a rider glances up from the bars. They need three answers: How long do I have to hold this? Is the trainer holding the planned watts? What comes next? Make the countdown the largest element. Keep measured and acknowledged watts side by side. Give the upcoming interval a visible destination on the horizon.

## From exploration to exercise

Ridgeline places the rider behind a forward-facing camera on an original Alpine course. As the road turns, the camera changes its angle to the nearby cliffs and distant ridges. The interval marker has its own waypoint strip, where approaching the flag means the next interval is close.

## Screen composition

At a 1200 × 660 design size, give roughly the upper 400 points to the road view. Place the workout name, current block and countdown on the shaded left, with the waypoint at lower right. Below the overlook, reserve one row for measured watts, acknowledged target and the next interval. Give the bottom band to the full-session profile. The position marker in this band represents the entire workout. The dot in the waypoint strip represents the current interval. Label both in assistive descriptions.

| Visual | Data contract | Rider reads it as |
| --- | --- | --- |
| Trail dot and flag | Dot position is active seconds in this interval divided by its prescribed duration. The flag is its end. Trail curvature is illustrative. | Distance to the next change |
| Animated road | Estimate speed from live watts and advance the camera by distance along the road. | Forward motion at the current effort |
| Countdown and block index | Use active time, freeze during pauses and pending transitions, use whole seconds rounded up. | How much longer to hold |
| Full profile | Block width is duration, height is prescribed watts. Keep the same scale for the whole ride. | Session structure and upcoming work |
| Fine light trace | Draw only valid measured power up to current active time, breaking at missing samples. | How the rider followed the plan |
| Next interval | Name, effective target and duration. Finish replaces the final destination. | What to prepare for |

**Worked frame.** At 21:48 in Tempo 3 × 8 with FTP 200 W, the rider is 2:48 into the second tempo repeat. Show 5:12 remaining, 164 W target and recovery at 110 W for 3:00. Place the dot 35% along the interval trail and the full-session cursor just past halfway through the 43-minute chart. At 27:00 the recovery begins once the trainer acknowledges its target.

## Art, type and motion

Use pine #183334 behind data, ivory #F6EFDA for primary type, sage #BECBBB for secondary labels and amber #F3CD89 for the acknowledged target and cursor. Apply a dark gradient beneath the workout text. Keep the center of the road visible. Ease the camera to a stop when the rider coasts. Freeze the camera during a workout pause, pending target or loss of live watts, then resume from that position. macOS Reduce Motion and the Animated scenery switch use a still from the same route.

## Native state behavior

| State | Overlook | Instrument behavior |
| --- | --- | --- |
| Work and recovery | Label the current interval. The flag identifies the next interval. | Show measured watts, acknowledged target, and the exact next duration. |
| Target pending | Hold the trail at the boundary. | Label the requested change pending; keep the last confirmed wattage distinct. |
| Paused or control lost | Freeze both markers. Use plain-language status in the countdown area. | Clear stale watts. Prioritize Resume or End. Reconnection requires rider action. |
| Ramp FTP test | Each one-minute step has its own flag. | Current measured watts, step target and time to increase. Keep End Effort reachable. |
| Self-paced FTP test | One destination for the scored effort. | Show lap average in the target slot and a 20-minute countdown. |
| Finish | Dot reaches the final flag. | Offer duration, average measured watts and save status. |

## Acceptance before native release

- On a 13-inch MacBook at normal riding distance, a rider can state remaining interval time, next target and whether control is active within five seconds.
- At 200% text size, reflow to stacked time, watts and next interval. Keep the controls reachable with a keyboard. Expose a text summary and announce each transition once.
- Reduce Motion uses a static frame of the pass and discrete progress updates. Instruments Only keeps the countdown, data and timeline.
- Higher steady power advances the camera faster. Coasting eases to a stop, and pausing or resuming preserves its position.
- Pausing at a boundary, resuming and changing intensity must preserve the meaning of both progress indicators. Verify the worked frame above against the workout engine.
- The bundled browser preview exercises normal interval progress, seeking and completion with simulated telemetry. Native trainer states, assistive technology and distance legibility require implementation checks.

## Projects to study

| Project | What to inspect | Decision here |
| --- | --- | --- |
| [Auuki](https://github.com/dvmarinoff/Auuki) | Browser-based structured workouts, ERG, resistance control and FIT recording | Use it as a behavior reference when documenting the switch from ERG to self-paced. Keep native Mac transport behind its own interface. |
| [GoldenCheetah Train charts](https://github.com/GoldenCheetah/GoldenCheetah/wiki/UG_ChartTypes_Train) | The workout editor overlays live power and other series once a workout starts | Use the plan and measured power on one time axis. Limit the main view to watts so it can be read across the handlebars. |
| [Serpentine](https://github.com/chrisperkles/serpentine) | A Mac cycling app combining structured ERG rides and FIT export | Review its local installation and ride export flow when the native app reaches distribution. Keep the first release focused on intervals. |

These links are design references. The preview uses original layout, graphics and implementation.

## Scenic route

The visual reference is Daniel Justin Lee’s [Scenic Drive Through Utah Mountains in 4K](https://www.youtube.com/watch?v=CqDNB344aS4). The 24 km in-app course is an original 3D environment with an Alpine approach, a limestone gorge, an exposed high pass, a tarn and a descent.

A camera follows a distance-sampled centerline at a speed estimated from live watts. At 100 W the first 24 km lap takes 62 minutes 31 seconds. The descent joins the opening shelf with a matched road tangent and elevation. Distance and speed carry through the crossing while the workout clock and recording continue. The renderer streams the opening terrain ahead of the rider on the previous lap.

The five stretches share a continuous road. Valley width, wall height, and forest density blend over distance. The lake and separate mountain landmarks come into view as the rider rounds bends and crests. The highlight reel jumps between viewpoints to show the full route in a short video.

Metal renders textured terrain, roads and roadside objects from the camera’s current position. The renderer generates upcoming terrain sections in the background and discards sections outside its visible range. This uses the same general ideas as [Unreal Engine’s terrain streaming](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine) and [Godot’s distance-based path following](https://docs.godotengine.org/en/stable/classes/class_pathfollow3d.html). The course and its scenery ship offline.

Thirteen fixed mountain landmarks use textured front and back slopes built from the painted crest profiles. Spruce, larch, pine, wildflower clusters, and low alpine shrubs use camera-facing foliage. A directional shadow map covers the nearby road and cliffs. The [opening concept](ridgeline-opening-concept.png) is the art reference for the playable scene.

## Cliff materials

The roadside outcrops have irregular polygonal faces with recessed joints. Each outcrop owns its complete mesh, including the cliff spanning the lap crossing. Loose stones cluster beneath the faces. Plant placement checks the full width of the canopy against the rock mesh footprint, including across the lap boundary.

The mountain shader blends three world-space projections so the rock face stays correctly oriented on steep slopes. It samples the rock at two scales and offsets the pattern gradually across the terrain. Layers of weathering vary the color over longer stretches. Normal maps add lighting detail to the rock, and slope and elevation control the transition into grass and scree. The material approach draws on [Godot’s triplanar detail mapping](https://docs.godotengine.org/en/4.3/tutorials/3d/standard_material_3d.html#triplanar-mapping) and the [Terrain3D shader design](https://github.com/TokisanGames/Terrain3D/blob/main/doc/docs/shader_design.md).

The bundled `AlpineCliffColor.jpg` and `AlpineCliffNormal.jpg` are the 1K diffuse and OpenGL normal maps from Amal Kumar’s [Marble Cliff 04](https://polyhaven.com/a/marble_cliff_04), released under [Poly Haven’s CC0 asset license](https://polyhaven.com/license). The shader adjusts the color for the route’s limestone palette.

### Painted course artwork

The opening concept, summit and plant atlases, sky and surface textures were created with the built-in image-generation tool. The game textures are in [the UI resources](../Sources/IntervalRoomUI/Resources). The painted surface sheet supplies grass, limestone for nearby bluffs, asphalt and the gravel shoulder. [Art prompts](RIDGELINE_ART.txt)

The opening valley road bends across a seven-arch limestone viaduct from 890 to 1,058 metres each lap. Use **Look back** (Option-R) for a rear view from the current position. Press it again to face forward. Riding continues in either view.

At 5.4 km each lap, the gorge road passes a limestone chapel with a copper spire and an open bell tower. During ordinary workouts, the Difficulty controls change the current and upcoming interval targets in five-percentage-point steps. Down Arrow lowers difficulty and Up Arrow raises it. FTP tests use their prescribed targets.
