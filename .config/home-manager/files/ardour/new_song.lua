-- Creates an empty song with lofi instruments, run by `songs new <name>`.
-- Environment: SONG_DIR, SONG_NAME, SF2.

local MIDI, AUDIO = ARDOUR.DataType ("midi"), ARDOUR.DataType ("audio")

local function add (route, index, proc, params)
	assert (not proc:isnil (), "effect missing")
	assert (route:add_processor_by_index (proc, index, nil, true) == 0, "effect not added")
	for i, value in pairs (params) do ARDOUR.LuaAPI.set_processor_param (proc, i, value) end
end

-- plays: 1 keys, 2 pads, 3 pads after pad-b (see keep_instrument.lua)
local function track (name, channel, program, tone, plays)
	local synth = ARDOUR.LuaAPI.new_plugin_info ("urn:ardour:a-fluidsynth", ARDOUR.PluginType.LV2)
	local list = Session:new_midi_track (ARDOUR.ChanCount (MIDI, 1), ARDOUR.ChanCount (AUDIO, 2), true, synth, nil, ARDOUR.RouteGroup (), 1, name, ARDOUR.PresentationInfo.max_order, ARDOUR.TrackMode.Normal, true, false)
	for t in list:iter () do
		assert (ARDOUR.LuaAPI.set_plugin_insert_property (t:nth_plugin (0):to_insert (), "urn:ardour:a-fluidsynth:sf2file", os.getenv ("SF2")), "soundfont not set")
		add (t, 0, ARDOUR.LuaAPI.new_luaproc (Session, "Keep Instrument"), { [0] = program, [1] = channel, [2] = tone, [3] = plays })
		-- Pads are always heard, live and recorded, keys only on the armed track.
		if plays > 1 then
			t:to_track ():monitoring_control ():set_value (ARDOUR.MonitorChoice.MonitorCue, PBD.GroupControlDisposition.NoGroup)
		end
		-- `songs` plugs the keyboard in
		t:input ():disconnect_all (nil)
	end
end

local ok, err = pcall (function ()
	AudioEngine:set_backend ("JACK/Pipewire", "", "")
	assert (AudioEngine:start () == 0, "no audio engine")
	assert (create_session (os.getenv ("SONG_DIR"), os.getenv ("SONG_NAME"), 48000), "session not created")
	local tempo = Temporal.TempoMap.write_copy ()
	tempo:set_tempo (Temporal.Tempo (72, 72, 4), Temporal.timepos_t (0))
	Temporal.TempoMap.update (tempo)
	track ("Drums", 10, 0, -2800, 2)
	track ("Percussion", 10, 0, -2800, 3)
	track ("Keys", 1, 0, -1200, 1)
	track ("Bass", 1, 32, -2400, 1)
	track ("Guitar", 1, 24, -1400, 1)
	local master = Session:master_out ()
	-- quiet pink hiss, then trim lows and highs, then a small room
	add (master, 0, ARDOUR.LuaAPI.new_luaproc (Session, "ACE Noise"), { [0] = -60, [1] = 2 })
	add (master, 1, ARDOUR.LuaAPI.new_luaproc (Session, "ACE High/Low Pass Filter"), { [0] = 1, [1] = 45, [3] = 1, [4] = 7000 })
	add (master, 2, ARDOUR.LuaAPI.new_plugin (Session, "urn:ardour:a-reverb", ARDOUR.PluginType.LV2, ""), { [0] = 0.15 })
	-- The synths load the soundfont in the background, and only then save it.
	ARDOUR.LuaAPI.usleep (5000000)
	Session:save_state ("")
	close_session ()
end)
if not ok then
	io.stderr:write ("songs: ", tostring (err), "\n")
	os.exit (1)
end
