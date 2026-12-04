--!strict
--[=[
	ControlIcons
	Job: The image for each key and button, by device, then by the KeyCode's name. Uploaded with tools/main.py, which
	keeps its own record in UI_Assets/uploaded_assets.json. A key with no icon here shows a plain blank key.
	Public: the table below
]=]

return {
	Keyboard = {
		E = "rbxassetid://98341435063533",
		F = "rbxassetid://86391434430543",
		C = "rbxassetid://123689825509160",
		I = "rbxassetid://90763621331754",
		M = "rbxassetid://80317716335927",
		Q = "rbxassetid://126101745099712",
		One = "rbxassetid://93845419120522",
		Two = "rbxassetid://96726484652374",
		Three = "rbxassetid://92534767608628",
		Four = "rbxassetid://135845408799961",
		Five = "rbxassetid://106625328426957",
		Six = "rbxassetid://107854300006584",
		LeftShift = "rbxassetid://86357097808670",
		RightShift = "rbxassetid://86357097808670",
		LeftControl = "rbxassetid://82319033839954",
		RightControl = "rbxassetid://82319033839954",
	},
	Xbox = {
		ButtonA = "rbxassetid://138015862708333",
		ButtonB = "rbxassetid://131910853993434",
		ButtonX = "rbxassetid://81807893173076",
		ButtonY = "rbxassetid://96716643459007",
		ButtonL1 = "rbxassetid://71128352154482",
		ButtonR1 = "rbxassetid://71122702099175",
		DPadUp = "rbxassetid://71662762305954",
		DPadDown = "rbxassetid://99263131300678",
		DPadLeft = "rbxassetid://116848898749536",
		DPadRight = "rbxassetid://121537974196170",
		ButtonL3 = "rbxassetid://137943552033714",
		ButtonR3 = "rbxassetid://86137600281082",
	},
	PlayStation = {
		ButtonA = "rbxassetid://78165597023391",
		ButtonB = "rbxassetid://112785411927053",
		ButtonX = "rbxassetid://121521231318157",
		ButtonY = "rbxassetid://79911123370351",
		ButtonL1 = "rbxassetid://108909806234297",
		ButtonR1 = "rbxassetid://83666026051617",
		ButtonL2 = "rbxassetid://113853188953384",
		ButtonR2 = "rbxassetid://119307250533684",
		DPadUp = "rbxassetid://71662762305954",
		DPadDown = "rbxassetid://99263131300678",
		DPadLeft = "rbxassetid://116848898749536",
		DPadRight = "rbxassetid://121537974196170",
		ButtonL3 = "rbxassetid://137943552033714",
		ButtonR3 = "rbxassetid://86137600281082",
	},
	-- A touch screen has no keys, so every world prompt shows the same tap icon.
	Touch = {
		Tap = "rbxassetid://78620608928475",
	},
}
