# RareScanner host contract

Connect owns activation and delivers the private context. The adapter returns plain rare candidates and minimap geometry. Core owns targeting, input, visible feedback, saved settings and world-coordinate conversion.

**Client preview** · WoW Forever, Classic Era, TBC Anniversary, Mists Classic, Retail. The [manifest](../tools/product.json) pins the tested interface numbers. Verify the host in game before release.

The older map menu reads the world map on [Era 1.15.9](https://www.curseforge.com/wow/addons/rarescanner/files/8493588), [TBC 2.5.6](https://www.curseforge.com/wow/addons/rarescanner/files/8399960) and [Mists 5.5.4.1](https://www.curseforge.com/wow/addons/rarescanner/files/8367251). In `RSWorldMapButtonMixin:SetupMenu` those builds set `self.mapID` from WorldMapFrame. A mismatched or unreadable map must skip enumeration and use the normal fallback and retry. Never move the map. [Retail 12.1.7.3](https://www.curseforge.com/wow/addons/rarescanner/files/10325564) and Forever use the owner’s parent map. Check both pin and area signatures.

## Source evidence and licensing

The inspected CurseForge packages by maqjav and Maggie Wazosky both declare interface 16001 in `RareScanner.toc`.

| Package | Source checked in the extracted package | Compatibility decision |
| --- | --- | --- |
| [Forever 1.60.1.24](https://www.curseforge.com/wow/addons/rarescanner/files/10414050) | `Core/Plugins/MapPlugin/RSOverlayMixin.lua` lines 46–68 and 125, `Core/Plugins/ExplorerPlugin/RSExplorerMixin.lua` from line 1434 | `SetInside` identifies area overlays. The first acquisition argument holds encoded spots. Explorer can build contours synchronously, so the adapter never selects Explorer rows on this layout. |
| [Forever 1.60.1.23](https://www.curseforge.com/wow/addons/rarescanner/files/10360582) | `Core/Plugins/MapPlugin/RSOverlayMixin.lua` line 30, `Core/Plugins/ExplorerPlugin/RSExplorerMixin.lua` lines 1401–1475 | The old signature starts with x and y. A local unit surface collects icon positions. A private completion token stops selection at loot pool release, before item group access. An unexpected error discards the entire read. |

Additional references use the 1.60.1.24 tree.

- `Core/Data/RSGeneralDB.lua` lines 463–510 and `Core/Plugins/MapPlugin/{RSEntityPinMixin,RSGroupPinMixin}.lua` describe active records, group members and mark replacement. Both world pin types delegate to `MapCanvas/RSPinMixin.lua` line 18. `Core/Service/POI/RSNpcPOI.lua` lines 54–57 distinguish discovered positions from database icons.
- `Core/Plugins/MapPlugin/RSWorldMapButtonMixin.lua` lines 144–477 construct localized NPC filter checkboxes before the containers section. Blizzard's `Blizzard_Menu/DropdownButton.lua` lines 237–250 store the generator on a hidden dropdown. The adapter supplies inert descriptions and never calls predicates, responders or hover scripts from this menu. RareScanner can internally populate its own name cache while generating labels.
- `Tables/ZoneTables.lua` lines 19–89 and `Tables/DungeonMapsTables.lua` identify synthetic dungeon keys. The eighth result of `GetInstanceInfo` identifies the instance. The adapter retains the legacy multi-wing associations and includes the additional instance mappings for 34, 129, 2959 and 3001 present in both packages.
- `Core/Service/RSMinimap.lua` lines 127, 257 and 655 use `HereBeDragons-Pins-2.0:AddMinimapIconMap`. The library signature is in `ExternalLibs/HereBeDragons/HereBeDragons-Pins-2.0.lua` line 601. `RSMinimapPinTemplate.xml` and `RSMinimapPinMixin.lua` in the map plugin bind tooltip scripts and allow delayed name resolution.

[RareScanner's CurseForge license](https://www.curseforge.com/wow/addons/rarescanner/license) is **All Rights Reserved**. Install it separately. This package includes no RareScanner source, assets, NPC catalogue, coordinates or third-party libraries. The adapter implements compatibility with the observed interfaces and uses numeric map identifiers. The [MIT license](../LICENSE) covers this project's own code. The earlier Next! `QuestTargets/RareScanner.lua` and its tests served as behavioral references.

## Scope, caching and lifecycle

- Marked search reads only the current character's active overlay IDs. It looks up individual localized names and sightings. A name alone cannot establish that an overlay represents an NPC. Only locale, confirmed NPC names or flags, and map IDs cross the marks persistence boundary.
- Zone search uses the current map and, in party instances, native floor groups plus synthetic wing menus. Outdoor entrance maps are excluded. Synthetic keys are never sent to spawn providers. A confirmed empty menu yields an empty snapshot. Failed or unresolved catalogues fall back to marks for three seconds. Usable partial catalogues remain searchable during retries.
- The menu refresh interval is 15 seconds. The spawn cache lasts 60 seconds and resets on provider changes. Missing optional NPC records retry after 15 seconds and failed reads after three. Up to eight cold reads run per batch across both maps of a mark. Continuations check the generation, combat, database, mode, provider and location. Marked batches reread active IDs. No event listener or recurring timer scans subzones.
- Store up to 512 independent area lists of at most 512 entries each and 1,024 static pins. Coordinates are copied on observation and decoded in batches. A full area supersedes QuestieDB. A static pin can supplement normalized QuestieDB points. A sighting supplies a last resort. Identical pins leave caches alone and unrelated map pins cannot cancel active zone work. Combat allows passive copying only.
- Names are merged before applying the 64-candidate and eight-point limits. If truncation is needed, squared distance on the current UI map favors nearby results. This is an approximation. Cross-map and world-distance ranking belong to Core.
- Existing and newly added minimap pins are checked for the RareScanner handler, parent, visibility, NPC identity and safe name. Geometry follows effective scale in UIParent units. The reported level is the pin's own level. Plain native left clicks use the highest valid hovered pin. Tooltip forwarding rechecks the POI. Post-hooks become inert on disable.

## Verification limits

The Lua 5.1 tests use synthetic host objects. A separate local simulation used the two packages' actual menu handlers and NPC/map tables, synthetic names and mocked game services. Across 21 Westfall reads per version, each menu ran once and returned eight rares. The area version made zero Explorer selections and contour calls. The icon version made eight selections and returned 60 points after limits.

WoWHated supplied Forever map, input, widget, minimap and dropdown references. Its Forever index lacks a complete globals list and cannot check every unknown function. The TBC index is approximate. Cross-flavor lint does not imply support outside Forever. The private APIs can change between builds. In-game verification still needs real map redraws, instance transitions, POI recycling, tooltip handoff, click focus, combat transitions, taint checks and frame-time measurements.
