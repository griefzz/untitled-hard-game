@tool
class_name Block
extends StaticBody3D
## A plain box for laying out levels. Change its size and colour in the inspector.

@export var size := Vector3(4.0, 1.0, 4.0):
	set(value):
		size = value
		_rebuild()

@export var color := Color(0.42, 0.45, 0.5):
	set(value):
		color = value
		_rebuild()

var _mesh: MeshInstance3D
var _collision: CollisionShape3D


func _ready() -> void:
	_mesh = MeshInstance3D.new()
	_collision = CollisionShape3D.new()
	add_child(_mesh)
	add_child(_collision)
	_rebuild()


func _rebuild() -> void:
	if _mesh == null:
		return
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	var box := BoxMesh.new()
	box.size = size
	box.material = material
	_mesh.mesh = box
	var shape := BoxShape3D.new()
	shape.size = size
	_collision.shape = shape
