"""The optional performance limit is independent of UI and dialogue toggles."""
from pathlib import Path
import tempfile
import unittest

from lupa.lua54 import LuaRuntime
from test_dialogue import FIXTURE, NATIVE_FIXTURE, SCRIPTS


ENGINE = """
    fps, calls, reads, writes, messages = 0, 0, 0, {}, {}
    system = {
        IsValid=function() return true end,
        GetConsoleVariableFloatValue=function(_, name)
            assert(name == 't.MaxFPS')
            reads=reads+1
            if read_error == reads then error('no readback') end
            return fps
        end,
        ExecuteConsoleCommand=function(_, world, command, controller)
            assert(world == player and controller == player)
            local number = assert(tonumber(command:match('^t%.MaxFPS (.+)$')))
            writes[#writes+1]=number
            if not reject then fps=number end
        end,
    }
    player={IsValid=function()return not traveling end}
    function StaticFindObject(name)
        if name ~= '/Script/Engine.Default__KismetSystemLibrary' then return end
        calls=calls+1
        return system
    end
    function FindFirstOf(name) assert(name=='PlayerController'); return player end
    function make(limit)
        return require('mv_frame_limit').new(limit, function(m) messages[#messages+1]=m end)
    end
"""


class FrameLimitTests(unittest.TestCase):
    def setUp(self):
        self.lua = LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("package.path = ... .. '/?.lua;' .. package.path", SCRIPTS.as_posix())
        self.lua.execute(ENGINE)

    def test_settings_are_opt_in_integer_only_and_preserved_after_save(self):
        settings = self.lua.eval("(require('settings'))")
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'user-settings.ini'
            self.assertEqual(settings.load(str(path)).mv_fps_limit, 0)
            for value in ['0', '30', '60', '240', '29', '-1', '241', '60.1', 'abc', '1e500', '60 test']:
                with self.subTest(value=value):
                    path.write_text('mv_fps_limit = ' + value + ' # local\n', encoding='utf-8')
                    values = settings.load(str(path))
                    expected = int(value) if value in ('30', '60', '240') else 0
                    self.assertEqual(values.mv_fps_limit, expected)
                    values.manual = False
                    settings.save(str(path), values)
                    self.assertEqual(settings.load(str(path)).mv_fps_limit, expected)

    def test_default_and_stricter_limit_make_no_writes(self):
        self.lua.execute("""
            local off=make(0); off:update(true); off:update(false)
            assert(calls==0)
            for _,current in ipairs({30,59.94,60}) do
                fps=current
                local cap=make(60);cap:update(true);cap:update(false)
                assert(fps==current)
            end
            assert(#writes==0)
        """)

    def test_repeated_performances_restore_each_previous_limit_once(self):
        self.lua.execute("""
            local cap=make(60)
            for _,old in ipairs({0, 144, 119.875, -1}) do
                fps=old
                for i=1,200 do cap:update(true) end
                assert(fps==60)
                for i=1,200 do cap:update(false) end
                assert(fps==old)
            end
            assert(calls==8 and #writes==8 and #messages==8)
        """)

    def test_external_override_is_preserved(self):
        self.lua.execute("""
            local cap=make(60)
            cap:update(true)
            fps=45
            cap:update(true);cap:update(false)
            assert(fps==45 and #writes==1)
        """)

    def test_unavailable_controller_during_map_travel_and_readback_failure(self):
        self.lua.execute("""
            local cap=make(60)
            traveling=true;cap:update(true);assert(#writes==0)
            traveling=false;read_error=3
            cap:update(true);cap:update(true)
            assert(fps==60 and #writes==1)
            traveling=true;cap:update(false);assert(fps==60)
            traveling=false;cap:update(false)
            assert(fps==0 and #writes==2)
        """)

    def test_rejected_write_stops_retrying_and_logs_once(self):
        self.lua.execute("""
            local cap=make(60)
            reject=true
            for i=1,100 do cap:update(true) end
            assert(fps==0 and #writes==12 and calls==12 and #messages==1)
            cap:update(false)
            assert(#writes==12 and #messages==1)
        """)

    def test_another_limit_selected_during_a_failed_readback_is_preserved(self):
        self.lua.execute("""
            local cap=make(60)
            read_error=2;cap:update(true)
            assert(fps==60)
            fps=90;cap:update(true);cap:update(false)
            assert(fps==90 and #writes==1)
        """)

    def test_slow_tick_applies_cap_only_when_master_is_on(self):
        self.lua.execute(FIXTURE + NATIVE_FIXTURE + """
            local load_settings=package.loaded.settings.load
            package.loaded.settings.load=function()
                local s=load_settings();s.mv_fps_limit=60;return s
            end
            now,notifications,timers=0,{},{}
            package.loaded.native_bridge.load().clock=function()return now end
            function NotifyOnNewObject(class,fn) notifications[class]=fn end
            function LoopInGameThreadWithDelay(ms,fn) timers[ms]=fn end
            package.loaded.ui_annotations={new=function()return {
                set_enabled=function()end, set_suspended=function()end, tick=function()end}end}
        """)
        self.lua.execute("assert(load(..., '@D:/mod/Scripts/main.lua'))()",
                         (SCRIPTS / 'main.lua').read_text(encoding='utf-8'))
        self.lua.execute("""
            StarlitFuriganaSetEnabled(false)
            local live={alive=true,IsValid=function(self)return self.alive end,
                GetAddress=function()return 888 end,
                GetFullName=function()return 'LiveManager :PersistentLevel.LiveManager_1' end}
            notifications['/Script/imal.LiveManager'](live)
            timers[250]();assert(calls==0)
            StarlitFuriganaSetEnabled(true);assert(fps==60)
            test_keys[Key.F7]();timers[250]();assert(fps==60)
            StarlitFuriganaSetEnabled(false);assert(fps==0)
            StarlitFuriganaSetEnabled(true);assert(fps==60)
            live.alive=false;now=0.3;timers[250]()
            assert(fps==0 and #writes==4)
        """)
