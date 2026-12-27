extends Node3D
## Scrap on the road: a brass hex nut for every active drop, rocking, bigger when it is worth more.
## All nuts are one MultiMesh (one draw call). Their places go to the graphics card as one array per frame, and
## nothing is created after setup().

const Rules = preload("res://scripts/sim/rules.gd")
const Sim = preload("res://scripts/sim/sim.gd")
const WorldView = preload("res://scripts/view/world_view.gd")

## All "ours", set by eye. A nut is drawn at the size of the last row whose value it reaches: [value, radius].
const SIZES := [[1, 0.36], [3, 0.5], [8, 0.7]]
const TILT := 1.1          ## radians a nut leans over, so the camera behind the player sees its hole
const ROCK_SPEED := 2.4
const ROCK := 0.6          ## radians it turns to each side: never edge-on, where it is a thin line
## Farther from the camera than this a nut grows with the distance, so it keeps its size on the screen (20 pixels
## for the smallest, in a window 1000 high) up to FAR_GROWTH times its real size.
const FULL_SIZE_WITHIN := 31.0
const FAR_GROWTH := 2.0
## Unshaded, so it is as bright far away as near; the dark edge parts it from the road and from the white lines.
const FACE := Color("#FFD23F")
const EDGE := Color("#432404")
const EDGE_FROM := 0.82     ## share of the radius where the dark edge starts
const HOVER := 0.07
const HOLE := 0.5          ## share of the radius
const HALF_THICK := 0.3    ## share of the radius
const SIDES := 12          ## corners and edge middles of the hexagon, so the hole can be round
const FLOATS := 12         ## per nut: three rows of a 3x4 transform

var _sim: Sim
var _nuts: MultiMesh
var _places := PackedFloat32Array()
var _t := 0.0


func setup(rules: Rules) -> void:
	var count := int(rules.t("scrap_pool"))
	_places.resize(count * FLOATS)
	_nuts = MultiMesh.new()
	_nuts.transform_format = MultiMesh.TRANSFORM_3D
	_nuts.mesh = _nut_mesh()
	_nuts.instance_count = count
	_nuts.visible_instance_count = 0
	var brass := StandardMaterial3D.new()
	brass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	brass.vertex_color_use_as_albedo = true
	brass.vertex_color_is_srgb = true
	brass.disable_fog = true
	var node := MultiMeshInstance3D.new()
	node.multimesh = _nuts
	node.material_override = brass
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)


## Point the view at a new game (restart).
func bind(sim: Sim) -> void:
	_sim = sim
	_nuts.visible_instance_count = 0


func sync(alpha: float, dt: float) -> void:
	_t += dt
	if _sim.drops.active_count() == 0:
		_nuts.visible_instance_count = 0
		return
	var tilt_sin := sin(TILT)
	var tilt_cos := cos(TILT)
	var room := _nuts.instance_count
	var n := 0
	for d in _sim.drops.pool:
		if not d.active or n >= room:
			continue
		var phase: float = d.serial * 1.7  # neighbours out of step
		var z := lerpf(d.prev_z, d.z, alpha)
		var size := _size_of(d.value) * clampf((z - WorldView.CAM_BACK) / FULL_SIZE_WITHIN, 1.0, FAR_GROWTH)
		var turn := PI + ROCK * sin(_t * ROCK_SPEED + phase)  # PI: the face looks back at the camera
		var s := sin(turn) * size
		var c := cos(turn) * size
		var pos := WorldView.view_pos(lerpf(d.prev_x, d.x, alpha), z,
			size * 1.1 + HOVER * sin(_t * 4.0 + phase))
		# Lean over (about x), then turn (about y), row by row.
		var at := n * FLOATS
		_places[at] = c
		_places[at + 1] = tilt_sin * s
		_places[at + 2] = tilt_cos * s
		_places[at + 3] = pos.x
		_places[at + 4] = 0.0
		_places[at + 5] = tilt_cos * size
		_places[at + 6] = -tilt_sin * size
		_places[at + 7] = pos.y
		_places[at + 8] = -s
		_places[at + 9] = tilt_sin * c
		_places[at + 10] = tilt_cos * c
		_places[at + 11] = pos.z
		n += 1
	if n > 0:
		_nuts.buffer = _places
	_nuts.visible_instance_count = n


static func _size_of(value: int) -> float:
	var radius: float = SIZES[0][1]
	for row: Array in SIZES:
		if value >= int(row[0]):
			radius = row[1]
	return radius


## A hexagon with a round hole, radius 1, its axis along y. No underside: the camera never sees it.
static func _nut_mesh() -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var up := Vector3(0.0, HALF_THICK, 0.0)
	for i in SIDES:
		var a_out := _outer(i)
		var b_out := _outer(i + 1)
		var a_in := _around(i) * HOLE
		var b_in := _around(i + 1) * HOLE
		var outward := (a_out + b_out).normalized()
		_quad(tool, a_out * EDGE_FROM + up, b_out * EDGE_FROM + up, b_in + up, a_in + up, Vector3.UP, FACE)
		_quad(tool, a_out + up, b_out + up, b_out * EDGE_FROM + up, a_out * EDGE_FROM + up, Vector3.UP, EDGE)
		_quad(tool, a_out - up, b_out - up, b_out + up, a_out + up, outward, EDGE)
		_quad(tool, a_in - up, b_in - up, b_in + up, a_in + up, -outward, EDGE)
	return tool.commit()


static func _around(i: int) -> Vector3:
	var angle := TAU * i / SIDES
	return Vector3(cos(angle), 0.0, sin(angle))


## Even steps are corners of the hexagon, odd steps the middles of its sides.
static func _outer(i: int) -> Vector3:
	return _around(i) * (1.0 if i % 2 == 0 else cos(PI / 6.0))


## facing: the side the quad is seen from.
static func _quad(tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, facing: Vector3, colour: Color) -> void:
	# Godot draws the side from which the corners run clockwise.
	var clockwise := (b - a).cross(c - a).dot(facing) < 0.0
	for corner: Vector3 in ([a, b, c, a, c, d] if clockwise else [a, c, b, a, d, c]):
		tool.set_color(colour)
		tool.add_vertex(corner)
