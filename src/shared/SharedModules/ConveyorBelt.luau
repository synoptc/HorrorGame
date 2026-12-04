--!strict
--[=[
	ConveyorBelt
	Job: Where a box on Conveyor Grab's belt is at any moment. The server and every client work it out the same way, so
	the server only has to say when each box left the dropper, and every screen moves its boxes smoothly with no network
	traffic. A box falls from the dropper's mouth for DropTime seconds, then rides the belt at Speed to the far end.
	Public: ConveyorBelt.Position(path, age) returns where the box's middle is, and whether it has reached the end.
	ConveyorBelt.FromAttributes(box) reads a box's path back from its attributes, as the server set them.
]=]

export type Path = {
	From: Vector3, -- The box's middle as it lands on the belt, under the dropper.
	To: Vector3, -- Its middle at the far end, inside the hole.
	Drop: number, -- How far above From it starts, in studs.
	DropTime: number, -- Seconds to fall onto the belt.
	Speed: number, -- Studs a second along the belt.
}

local ConveyorBelt = {}

function ConveyorBelt.Position(path: Path, age: number): (Vector3, boolean)
	if age < path.DropTime then
		-- Falling: slow at first, then faster, like a real drop.
		local fall = math.max(age, 0) / path.DropTime
		return path.From + Vector3.yAxis * (path.Drop * (1 - fall * fall)), false
	end
	local line = path.To - path.From
	local travelled = (age - path.DropTime) * path.Speed
	if travelled >= line.Magnitude then
		return path.To, true
	end
	return path.From + line.Unit * travelled, false
end

function ConveyorBelt.FromAttributes(box: Instance): Path?
	local from, to = box:GetAttribute("From"), box:GetAttribute("To")
	local drop, dropTime, speed = box:GetAttribute("Drop"), box:GetAttribute("DropTime"), box:GetAttribute("Speed")
	if typeof(from) ~= "Vector3" or typeof(to) ~= "Vector3" then
		return nil
	end
	if type(drop) ~= "number" or type(dropTime) ~= "number" or type(speed) ~= "number" or dropTime <= 0 then
		return nil
	end
	return { From = from, To = to, Drop = drop, DropTime = dropTime, Speed = speed }
end

return ConveyorBelt
