"""RareScanner compatibility tests using synthetic host objects in Lua 5.1."""

from pathlib import Path

import pytest
from lupa.lua51 import LuaRuntime


@pytest.fixture
def run():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute("""
        ns = {}
        now, map, locale, version, current, provider = 0, 7, "deDE", 16001, true, 1
        hooks, timers, changes, reads, menus, saves, pulses = {}, {}, {}, {}, {}, 0, {}
        active, names, found, entries, libs = {}, {}, {}, {}, {}
        db = {char={overlayActive=active}, global={rare_names={deDE=names}, rares_found=found}}
        libs["AceAddon-3.0"] = {GetAddon=function(_, name, silent)
            assert(name=="RareScanner" and silent)
            return {db=db}
        end}
        function LibStub(name) return libs[name] end
        function GetBuildInfo() return nil, nil, nil, version end
        function GetLocale() return locale end
        function GetTime() return now end
        function GetInstanceInfo() return nil, instance and "party", nil,nil,nil,nil,nil,instance end
        function InCombatLockdown() return combat or false end
        function IsShiftKeyDown() return shift end
        function IsControlKeyDown() return ctrl end
        function IsAltKeyDown() return alt end
        function hooksecurefunc(obj, method, fn)
            assert(type(obj[method])=="function" and not hooks[obj])
            hooks[obj] = fn
        end
        secret = setmetatable({}, {__index=function() error("secret accessed") end})
        function issecretvalue(v) return rawequal(secret, v) end
        C_Timer = {After=function(_,fn) timers[#timers+1] = fn end}
        function tick()
            local batch = timers
            timers = {}
            now = now + .01
            for _, fn in ipairs(batch) do fn() end
        end
        function noop() end
        C_Map = {GetBestMapForUnit=function() return map end,
            GetMapArtID=function(m) assert(m<100000) if not pending then return 42 end end,
            GetPlayerMapPosition=function() return {GetXY=function() return .9,.9 end} end}
        Enum = {UIMapType={Dungeon=4}}
        RSOverlayMixin = {OnAcquired=noop, SetInside=noop}
        RSPinMixin = {OnAcquired=noop}
        RSExplorerRareList = {OnElementSelectionChanged=function() explorer=true; error("contour") end}
        DropdownButtonMixin = {SetupMenu=function(self, fn)
            assert(not self:IsShown())
            self.menuGenerator=fn
        end}
        RSWorldMapButtonMixin = {SetupMenu=function(self)
            local id = self:GetParent():GetMapID()
            menus[#menus+1] = id
            DropdownButtonMixin.SetupMenu(self, function(_,root)
                local npc = root:CreateButton("|T123:14|t "..(npcLabel or "NPCs"))
                local filter = npc:CreateButton(filterLabel or "Filter NPCs")
                for _,label in ipairs(entries[id] or {}) do
                    filter:CreateCheckbox(label, error, error):SetEnabled(error)
                end
                if broken then error("host error") end
                root:CreateButton("Containers")
                afterContainers = true
            end)
        end}
        function copy(t)
            if type(t)~="table" then return t end
            local out={}
            for k,v in pairs(t) do out[k]=copy(v) end
            return out
        end
        ctx = {IsCurrent=function() return current end, ZoneMode=function() return zone==true end,
            GetMarks=function() return copy(saved) end,
            SaveMarks=function(v) saves=saves+1; saved=copy(v) end,
            ProviderRevision=function() return provider end,
            NpcMapPoints=function(id,m)
                assert(m<100000)
                reads[#reads+1] = {id,m}
                if lookup then return lookup(id,m) end
            end,
            Invalidate=function(why) changes[#changes+1]=why end,
            Hover=function(pulse) pulses[#pulses+1]=pulse end}
        function start()
            assert(A.IsAvailable(ctx)==true)
            assert(A.OnEnable(ctx)~=false)
        end
        function rows()
            local s = A.GetSnapshot(ctx,{})
            assert(s.status=="ready", s.status)
            return s.candidates
        end
        function mark(id,name,m,spots)
            active[id]=active[id] or {}
            hooks[RSOverlayMixin]({},spots or {},0,0,0,{POI={entityID=id,isNpc=true,name=name,mapID=m}})
        end
        function pin(id,x,y)
            hooks[RSPinMixin]({}, {entityID=id,mapID=map,isNpc=true,x=x,y=y}, {})
        end
    """)
    lua.execute((Path(__file__).parents[1] / "Adapter.lua").read_text(encoding="utf-8"), "Test", lua.globals().ns)
    lua.execute("A=ns.Adapter")
    return lua.execute


def test_late_host_strict_availability_revision_and_empty(run):
    run("""
        assert(next(hooks)==nil)
        version=120001; assert(A.IsAvailable(ctx)==false)
        version=11509; assert(A.IsAvailable(ctx)==true)
        version=16001
        local ace=libs["AceAddon-3.0"]
        libs["AceAddon-3.0"]=nil; assert(A.IsAvailable(ctx)==false)
        libs["AceAddon-3.0"]={GetAddon=error}; assert(A.IsAvailable(ctx)==false)
        libs["AceAddon-3.0"]=ace; start()
        local a=A.GetSnapshot(ctx,{requestedRevision=12})
        local b=A.GetSnapshot(ctx,{revision=a.revision,requestedRevision=13})
        assert(a.revision>=12 and b.revision>a.revision and #rows()==0)
        assert(A.GetSnapshot(ctx,{revision=b.revision}).revision==b.revision)
        assert(a.candidates~=b.candidates)
        combat=true; assert(A.GetSnapshot(ctx,{}).status=="unavailable")
        combat=false; current=false; assert(A.GetSnapshot(ctx,{}).status=="unavailable")
    """)


def test_persistence_localized_identity_recycling_and_unmark(run):
    run("""
        start()
        mark(1,"|cffffffff Bär |r",7)
        mark(2,nil,7)
        active[3]={}; names[3]="Not proven"
        names[1]="Lokaler Bär"
        local r=rows()
        assert(#r==1 and r[1].targetName=="Lokaler Bär")
        assert(r[1].scope=="rare" and r[1].intent=="rare" and r[1].entityKind=="mob")
        assert(saved.names[1]=="Bär" and saved.names[2]==true and saved.maps[1]==7)
        names[1]=nil; names[2]="Bär"; assert(#rows()==1 and saves==1)
        A.OnDisable(ctx); start()
        assert(rows()[1].targetName=="Bär")
        active[1]=nil
        hooks[RSOverlayMixin]({}, {},0,0,0,{entityID=2,mapID=7,isNpc=false},true)
        assert(#rows()==0 and next(saved.names)==nil and next(saved.maps)==nil)
        mark(4,"A",7); rows()
        locale="frFR"; A.OnDisable(ctx); start()
        assert(#rows()==0 and saved.locale=="frFR")
    """)


def test_area_snapshots_copy_deduplicate_and_override_static_and_questie(run):
    run("""
        zone=true; entries[7]={"Wolf (5)", "Wolf (6)"}
        lookup=function(id,m) return {{mapID=m,x=.4,y=.5},{mapID=8,x=.3,y=.4}} end
        start()
        pin(5,.1,.2)
        assert(#reads==0 and #menus==0)
        local a=rows()[1].knownSpawns
        assert(#a==2 and #reads==2)
        a[1].x=0; pin(5,.2,.3)
        local b=rows()[1].knownSpawns
        assert(#b==2 and b[1].x==.4 and #reads==2 and #menus==1)
        local spots={"1000-3000", "1000-3000", "0000-0000", "junk"}
        mark(5,"Wolf",7,spots)
        spots[1]="6000-7000"
        assert(rows()[1].knownSpawns[1].x==.1)
        mark(5,"Wolf",7,spots)
        active[5]=nil
        assert(#rows()[1].knownSpawns==3 and #menus==1 and not explorer)
        provider=2; rows(); assert(#reads==3)
        now=61; rows(); assert(#reads==4 and #menus==2)
    """)


def test_untrusted_fields_group_members_and_sighting_fallback(run):
    run("""
        zone=true; entries[7]={"Wolf (5)", "Snake (6)", "Ox (7)", "Bad/stop (8)",secret}
        entries[7][5]=nil
        found[5]={mapID=7,coordX="4500",coordY=5000}
        found[6]={mapID=9,coordX=.5,coordY=.5}
        start()
        hooks[RSPinMixin]({}, {isGroup=true, POIs={
            {isNpc=true,entityID=7,mapID=7,x=.3,y=.7},
            {isNpc=true,entityID=6,mapID=7,x=.8,y=.5,foundTime=2},
            {isNpc=true,entityID=5,mapID=7,x=secret,y=.2},
            {isNpc=true,entityID=5,mapID=7,x=.2,y=.3,custom=true},secret}}, {})
        hooks[RSPinMixin]({}, {entityID=5,mapID=7,isNpc=true,x=.8,y=.7})
        local a=rows()
        assert(#a==3 and a[1].knownSpawns[1].x==.3 and not a[2].knownSpawns)
        assert(a[3].knownSpawns[1].x==.45)
        zone=false; mark(9,secret,7,{secret}); mark(10,"x; /run",7)
        assert(#rows()==0)
    """)


def test_realistic_localized_menu_pending_failure_and_empty_zone(run):
    run("""
        zone=true; npcLabel="NSCs"; filterLabel="Filtern"
        local labels=setmetatable({MAP_MENU_RARE_NPCS=npcLabel,MAP_MENU_FILTER_NPCS=filterLabel,
            MAP_MENU_CONTAINERS="Containers"},{__index=error})
        libs["AceLocale-3.0"]={GetLocale=function() return labels end}
        entries[7]={"1","|A:s:2:2|a Katze (2)"}
        start(); mark(4,"Mark",7)
        assert(rows()[1].targetName=="Katze" and not afterContainers)
        broken=true; now=3.1; assert(rows()[1].targetName=="Mark")
        broken=false; entries[7]={}; now=4; assert(rows()[1].targetName=="Mark")
        pending=true; now=7; assert(rows()[1].targetName=="Mark")
        pending=false; now=11; assert(#rows()==0)
        for i=1,20 do assert(#rows()==0) end
        assert(#menus==4)
        now=27; entries[7]={"changed shape"}; assert(rows()[1].targetName=="Mark")
    """)


def test_dungeon_native_floors_synthetic_wings_and_entrance(run):
    run("""
        zone=true; instance=189
        C_Map.GetMapInfo=function() return {mapType=4} end
        C_Map.GetMapGroupID=function() return 1 end
        C_Map.GetMapGroupMembersInfo=function() return {{mapID=7},{mapID=8}} end
        entries[8]={"Wolf (2)"}; entries[100033]={"Snake (3)"}; entries[100035]={"Bear (1)"}
        pending=true; start()
        assert(#rows()==3 and #menus==6 and #reads==1 and reads[1][2]==8)
        C_Map.GetMapInfo=function() return {mapType=3} end
        map=12; entries[12]={"Outdoor (5)"}
        assert(#rows()==2 and #menus==10 and #reads==1)
    """)


def test_icons_legacy_stop_before_loot_discard_partial_and_retry(run):
    run("""
        RSOverlayMixin.SetInside=nil
        calls=0
        function RSExplorerRareList:OnElementSelectionChanged(data, selected)
            calls=calls+1
            local host=self:GetParent()
            local m=host.RareInfo.Map
            assert(data.entityID==3 and selected and m.mapArtID==42)
            m.iconsPool:Acquire():SetPoint("CENTER",m,"TOPLEFT",.25,-.6)
            if calls==1 then error("partial") end
            host.lootItemsPool:ReleaseAll()
            touchedLoot=true
        end
        start()
        active[3]={}
        hooks[RSOverlayMixin]({}, 5000,1000,0,0,0,{POI={entityID=3,name="Bear",isNpc=true,mapID=7}})
        pending=true; assert(#rows()[1].knownSpawns==1 and calls==0)
        pending=false; now=4; assert(#rows()[1].knownSpawns==1 and calls==1)
        now=5; rows(); assert(calls==1)
        now=8; local a=rows()[1].knownSpawns
        assert(#a==2 and calls==2 and not touchedLoot and #reads==0)
        assert(a[1].x==.5 and a[2].y==.6)
    """)


def test_marked_two_maps_share_budget_recheck_live_marks_and_disable(run):
    run("""
        start()
        for i=1,12 do mark(i,"Mob"..i,8) end
        assert(#rows()==12 and #rows()==12 and #reads==8)
        for i=1,12 do active[i]=nil end
        tick(); assert(#reads==8 and #rows()==0)
        for i=20,38 do mark(i,"Mob"..i,8) end
        rows(); local n=#reads
        assert(n==16)
        tick(); assert(#reads==n+8)
        A.OnDisable(ctx)
        local before=#changes
        mark(99,"Gone",7); tick()
        assert(#reads==n+8 and #changes==before)
    """)


def test_zone_batches_abort_on_combat_move_and_stale_generation(run):
    run("""
        entries[7]={}; zone=true
        for i=1,22 do entries[7][i]="Mob ("..i..")" end
        start(); rows(); rows()
        assert(#reads==8)
        tick(); assert(#reads==16 and #changes>0)
        combat=true; tick(); assert(#reads==16)
        combat=false; provider=2; rows(); assert(#reads==24)
        map=8; tick(); assert(#reads==24 and #menus==1)
        map=7; provider=3; rows(); current=false
        local n=#reads; tick(); assert(#reads==n)
    """)


def test_limits_keep_nearest_and_reject_bad_coordinates(run):
    run("""
        zone=true; entries[7]={}
        for i=1,70 do entries[7][i]=string.format("Mob%02d (%d)",i,i) end
        lookup=function(id,m)
            local points={{mapID=m,x=secret,y=.1},{mapID=m,x=0/0,y=0},{mapID=m,x=2,y=1}}
            for i=1,9 do points[#points+1]={mapID=m,x=i/100,y=.1} end
            if id==70 then points[#points+1]={mapID=m,x=.9,y=.9} end
            return points
        end
        start(); assert(#rows()==64)
        for i=1,10 do tick() end
        local r=rows()
        assert(#reads==70 and #r==64 and r[1].targetName=="Mob70")
        assert(#r[1].knownSpawns==8 and r[1].knownSpawns[1].x==.9)
    """)


@pytest.fixture
def minimap(run):
    run("""
        function script(self, event, fn)
            assert(not self[event.."Hook"])
            self[event.."Hook"]=fn
            return true
        end
        Minimap={HookScript=script,GetChildren=function() return first, foreign end}
        UIParent={GetEffectiveScale=function() return .75 end}
        enters, leaves = 0, 0
        RSMinimapPinMixin={OnEnter=function() enters=enters+1 end}
        function makePin(label,level)
            return {
                POI={entityID=7,isNpc=true,name=label},
                OnEnter=RSMinimapPinMixin.OnEnter, HookScript=script,
                GetScript=function(_, event)
                    if event=="OnEnter" then
                        return function(pin) pin:OnEnter(); pin:OnEnterHook() end
                    elseif event=="OnLeave" then return function() leaves=leaves+1 end end
                end,
                GetParent=function(self) return self.parent or Minimap end,
                GetFrameStrata=function() return "MEDIUM" end,
                GetFrameLevel=function() return level end,
                IsVisible=function(self) return not self.hidden end, IsMouseOver=function() return true end,
                GetWidth=function() return 18 end, GetHeight=function() return 20 end,
                GetCenter=function(self) return self.x or 84,55 end,
                GetEffectiveScale=function() return 1.5 end,
            }
        end
        hbd={AddMinimapIconMap=noop}; libs["HereBeDragons-Pins-2.0"]=hbd
        first=makePin("Bär",8); foreign=makePin("Wrong",50); foreign.OnEnter=noop
        start()
    """)
    return run


def test_hover_scaled_fresh_tooltips_and_pooled_identity(minimap):
    minimap("""
        assert(not foreign.OnEnterHook)
        first:OnEnterHook()
        local h=A.GetHover(ctx)
        assert(h.name=="Bär" and h.x==168 and h.y==110 and h.width==36 and h.height==40)
        assert(h.strata=="MEDIUM" and h.level==8 and pulses[1]==false)
        A.HoverEvent(ctx,"enter")
        assert(enters==1 and #pulses==1)
        first.x=99; first.POI.name="Großer Bär"
        assert(A.GetHover(ctx).x==198 and A.GetHover(ctx).name=="Großer Bär")
        A.HoverEvent(ctx,"leave")
        assert(leaves==1 and not A.GetHover(ctx))
        first:OnEnterHook(); first.POI=copy(first.POI)
        assert(not A.GetHover(ctx)); A.HoverEvent(ctx,"enter"); assert(enters==1)
        first:OnEnterHook(); first.POI.entityID=4
        assert(not A.GetHover(ctx))
        first:OnEnterHook(); first.hidden=true; assert(not A.GetHover(ctx))
        first.hidden=false; assert(not A.GetHover(ctx))
        first:OnEnterHook(); A.HoverEvent(ctx,"clear"); assert(not A.GetHover(ctx))
    """)


def test_late_pin_and_native_click_ignore_modifiers_combat_and_retired_hooks(minimap):
    minimap("""
        local late=makePin("Wolf",11)
        hooks[hbd](hbd,{},late)
        Minimap:OnMouseUpHook("LeftButton")
        assert(A.GetHover(ctx).name=="Wolf" and pulses[1]==true)
        late.POI.worldmap=true; Minimap:OnMouseUpHook("LeftButton")
        assert(A.GetHover(ctx).name=="Bär" and #pulses==2)
        shift=true; Minimap:OnMouseUpHook("LeftButton"); shift=false
        ctrl=true; Minimap:OnMouseUpHook("LeftButton"); ctrl=false
        alt=true; Minimap:OnMouseUpHook("LeftButton"); alt=false
        Minimap:OnMouseUpHook("RightButton")
        combat=true; first:OnEnterHook(); Minimap:OnMouseUpHook("LeftButton")
        assert(not A.GetHover(ctx) and #pulses==2)
        combat=false; first.POI.name=secret; first:OnEnterHook()
        first.POI.name="bad;name"; first:OnEnterHook()
        first.POI.name="Bär"; first.x=secret; first:OnEnterHook()
        first.x=22; first.parent={}; first:OnEnterHook()
        assert(#pulses==2 and not A.GetHover(ctx))
        A.OnDisable(ctx); first.parent=nil
        first:OnEnterHook(); Minimap:OnMouseUpHook("LeftButton")
        assert(#pulses==2)
        start(); first:OnEnterHook(); assert(#pulses==3)
        current=false; first:OnEnterHook(); assert(#pulses==3 and not A.GetHover(ctx))
    """)


def test_provider_failure_miss_ttl_and_overlay_recovery(run):
    run("""
        zone=true; entries[7]={"Wolf (2)"}
        lookup=function() error("DB failure") end
        start(); assert(not rows()[1].knownSpawns)
        now=2; rows(); assert(#reads==1)
        lookup=nil; now=3; rows(); assert(#reads==2)
        now=11; rows(); assert(#reads==2)
        now=19; rows(); assert(#reads==3)
        local long={}
        for i=1,513 do long[i]="2000-3000" end
        mark(2,"Wolf",7,long)
        assert(not rows()[1].knownSpawns)
        mark(2,"Wolf",7,{"6000-5000"})
        assert(rows()[1].knownSpawns[1].x==.6)
        hooks[RSOverlayMixin]({}, {},0,0,0,{entityID=2,mapID=7,isNpc=false},true)
        assert(not rows()[1].knownSpawns)
        mark(2,"Wolf",7,{"2000-3000"})
        assert(rows()[1].knownSpawns[1].x==.2)
    """)



def test_passive_combat_observation_no_lookups_until_next_live_read(run):
    run("""
        start()
        combat=true; mark(2,"Wolf",7,{"2345-5678"})
        assert(#changes==0 and #reads==0 and not saved)
        combat=false
        local r=rows()
        assert(#r==1 and r[1].knownSpawns[1].x==.2345 and #reads==0)
    """)


def test_separate_fifo_limits_late_load_replaced_mixin_and_pin_coalescing(run):
    run("""
        zone=true; entries[7]={"Wolf (1)","Ox (2)"}
        local old=RSPinMixin
        RSPinMixin=nil; start()
        mark(1,"Wolf",7,{"1200-3400"})
        active[1]=nil; rows()
        RSPinMixin=old; rows()
        local before=#changes
        for i=2,1026 do pin(i,.2,.3) end
        local r=rows()
        assert(#changes==before+1 and #menus==1 and #reads==1)
        assert(not r[1].knownSpawns and r[2].knownSpawns[1].x==.12)
        RSPinMixin={OnAcquired=noop}; rows()
        hooks[old]({}, {mapID=7,isNpc=true,entityID=2,x=.5,y=.7},{})
        assert(not rows()[1].knownSpawns)
        pin(2,.3,.4); assert(rows()[1].knownSpawns[1].x==.3)
        local at=#changes
        pin(2,.3,.4); assert(#changes==at)
    """)


def test_unrelated_redraw_preserves_pending_zone_work_and_deadline(run):
    run("""
        zone=true; entries[7]={}
        for i=1,16 do entries[7][i]="Rare "..i.." ("..i..")" end
        start(); rows()
        local signals=#changes
        pin(999,.5,.5)
        tick()
        assert(#reads==16 and #changes==signals+1 and #menus==1)
        now=14; pin(3,.3,.4); rows(); assert(#menus==1)
        now=15; rows(); assert(#menus==2)
    """)


def test_no_global_database_enumeration_or_heavy_event_observers(run):
    run("""
        local each=pairs
        function pairs(t)
            assert(t~=names and t~=found and t~=db.global)
            return each(t)
        end
        found[99]={mapID=7,coordX=.5,coordY=.7}
        active[99]={}; names[99]="Owl"
        start()
        for i=1,24 do assert(rows()[1].targetName=="Owl") end
        assert(#reads==1 and #menus==0)
    """)
    source = (Path(__file__).parents[1] / "Adapter.lua").read_text()
    for forbidden in ("RegisterEvent(", "NewTicker(", "CreateFrame(", "SetAttribute(", "SetPoint(\"CENTER\""):
        assert forbidden not in source


@pytest.mark.parametrize("interface", [11509, 20506, 50504])
def test_world_map_menu_never_attributes_a_different_zone_to_the_player(run, interface):
    run("""
        version=...
        zone=true
        RSOverlayMixin.SetInside=nil
        local viewed,calls=8,0
        RSWorldMapButtonMixin.SetupMenu=function(self)
            -- Era, TBC and Mists read WorldMapFrame instead of the owner.
            self.mapID=viewed
            DropdownButtonMixin.SetupMenu(self,function(_,root)
                calls=calls+1
                local submenu=root:CreateButton("NPCs"):CreateButton("Filter NPCs")
                submenu:CreateCheckbox(viewed==map and "Local (3)" or "Other (4)")
                root:CreateButton("Containers")
            end)
        end
        start()
        for i=1,100 do assert(#rows()==0) end
        assert(calls==0)
        viewed=secret; now=4; assert(#rows()==0)
        viewed=nil; now=8; assert(#rows()==0 and calls==0)
        viewed=map; now=12; assert(rows()[1].targetName=="Local" and calls==1)
        viewed=8; now=13; assert(rows()[1].targetName=="Local" and calls==1)
        map=9; now=14; assert(#rows()==0 and calls==1)
    """, interface)
