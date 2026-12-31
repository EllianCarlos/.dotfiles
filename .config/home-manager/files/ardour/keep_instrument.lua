ardour {
	["type"] = "dsp",
	name = "Keep Instrument",
	category = "Utility",
	description = [[Picks which part of the keyboard a track plays (keys, pads, second pad bank) and re-sends its instrument and filter setting once a second. The bundled fluidsynth plugin does not save the chosen instrument, this does.]]
}

function dsp_ioconfig ()
	return { { midi_in = 1, midi_out = 1, audio_in = 0, audio_out = 0 } }
end

function dsp_params ()
	return {
		{ type = "input", name = "Program", min = 0, max = 127, default = 0, integer = true },
		{ type = "input", name = "Channel", min = 1, max = 16, default = 1, integer = true },
		-- shift of the synth's low-pass filter in cents, lower is duller
		{ type = "input", name = "Tone", min = -6000, max = 0, default = 0, integer = true },
		-- 0 everything, 1 keys, 2 pads, 3 pads after pad-b
		{ type = "input", name = "Plays", min = 0, max = 3, default = 0, integer = true },
	}
end

-- What the SMK25 sends -> General MIDI drum.
local PADS = {
	[36] = 36, -- kick
	[37] = 38, -- snare
	[38] = 37, -- rimclick
	[39] = 39, -- clap
	[40] = 42, -- closed hat
	[41] = 46, -- open hat
	[42] = 44, -- pedal hat
	[43] = 51, -- ride
}
local PADS_B = {
	[96] = 70, -- maracas
	[97] = 69, -- cabasa
	[98] = 54, -- tambourine
	[99] = 64, -- low conga
	[100] = 63, -- high conga
	[101] = 60, -- bongo
	[102] = 75, -- claves
	[103] = 81, -- triangle
}

local rate, wait = 48000, 0

function dsp_init (sample_rate)
	rate, wait = sample_rate, 0
end

-- The message this track should play, or nil to drop it.
function route (data, plays, channel)
	local kind, from = data[1] & 0xF0, data[1] & 0x0F
	if plays == 0 or kind == 0xF0 then
		return data
	elseif plays == 1 then
		if from ~= 0 then return nil end
		return { kind + channel, data[2], data[3] }
	end
	-- Pads: notes only, their pressure messages are noise.
	local map = PADS
	if plays == 3 then map = PADS_B end
	if (kind ~= 0x80 and kind ~= 0x90) or (plays == 2 and from ~= 9) then
		return nil
	end
	local note, velocity = map[data[2]], data[3]
	if not note then return nil end
	-- The second bank always sends full velocity.
	if plays == 3 and kind == 0x90 and velocity > 0 then velocity = 90 end
	return { kind + channel, note, velocity }
end

function dsp_run (_, _, n_samples)
	local ctrl = CtrlPorts:array ()
	local channel, plays = math.floor (ctrl[2]) - 1, math.floor (ctrl[4])
	local out = 1
	wait = wait - n_samples
	if wait <= 0 then
		-- SoundFont NRPN: CC 99 = 120, CC 98 = generator 8 (filter cutoff)
		local shift = 8192 + math.floor (ctrl[3] / 2)
		midiout[1] = { time = 1, data = { 0xC0 + channel, math.floor (ctrl[1]) } }
		midiout[2] = { time = 1, data = { 0xB0 + channel, 99, 120 } }
		midiout[3] = { time = 1, data = { 0xB0 + channel, 98, 8 } }
		midiout[4] = { time = 1, data = { 0xB0 + channel, 38, shift % 128 } }
		midiout[5] = { time = 1, data = { 0xB0 + channel, 6, shift // 128 } }
		out, wait = 6, rate
	end
	for _, event in pairs (midiin) do
		local data = route (event.data, plays, channel)
		if data then
			midiout[out] = { time = event.time, data = data }
			out = out + 1
		end
	end
end
