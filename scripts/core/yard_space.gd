extends RefCounted

# Enemies avoid the train's protected circle.
const PURSUIT := "@pursuit"

var bounds: Rect2
var walls: Array[Rect2] = []
var door: Vector2
var radius: float
var cell: int
var grids := {}

static func point(data: Dictionary) -> Vector2:
    return Vector2(data.x, data.y)

static func rect(a: Array) -> Rect2:
    return Rect2(a[0], a[1], a[2] - a[0], a[3] - a[1])

func _init(level: Dictionary, settings: Dictionary) -> void:
    bounds = rect(level.bounds)
    door = point(level.extraction)
    radius = level.extraction.radius
    cell = settings.grid_px
    for item in level.solids:
        walls.append(rect(item.rect))

func safe(p: Vector2) -> bool:
    return p.distance_squared_to(door) <= radius * radius

func legal(p: Vector2, r: float, policy := "") -> bool:
    if p != p.clamp(bounds.position, bounds.end):
        return false
    if policy == PURSUIT and safe(p):
        return false
    for w in walls:
        if w.grow(r).has_point(p):
            return false
    return true

# Fraction along the segment. A wall wins a tie with a body.
static func circle(a: Vector2, b: Vector2, center: Vector2, r: float) -> float:
    if a.distance_squared_to(center) <= r * r:
        return 0.0
    if a == b:
        return INF
    var t := Geometry2D.segment_intersects_circle(a, b, center, r)
    return t if t >= 0 and t <= 1 else INF

func obstruction(a: Vector2, b: Vector2, r := 0.0, stop_at_door := false) -> float:
    var first := circle(a, b, door, radius) if stop_at_door else INF
    var d := b - a
    for wall in walls:
        var w := wall.grow(r)
        var low := 0.0
        var high := 1.0
        for axis in 2:
            if is_zero_approx(d[axis]):
                if a[axis] < w.position[axis] or a[axis] > w.end[axis]:
                    high = -1.0
                    break
            else:
                var start := (w.position[axis] - a[axis]) / d[axis]
                var end := (w.end[axis] - a[axis]) / d[axis]
                low = maxf(low, minf(start, end))
                high = minf(high, maxf(start, end))
        if low <= high:
            first = minf(first, low)
    return first

func limit(p: Vector2, _policy := "") -> Vector2:
    return p.clamp(bounds.position, bounds.end)

func sweep(a: Vector2, motion: Vector2, r: float, policy := "", bodies: Array = []) -> Vector2:
    var b := limit(a + motion, policy)
    var t := obstruction(a, b, r, policy == PURSUIT)
    for body in bodies:
        var offset: Vector2 = body.pos - a
        if offset.dot(b - a) > 0:
            t = minf(t, circle(a, b, body.pos, r + body.radius))
    return b if t == INF else a.move_toward(b, maxf(0, a.distance_to(b) * t - 0.01))

func slide(a: Vector2, motion: Vector2, r: float, policy := "", bodies: Array = []) -> Vector2:
    var p := sweep(a, motion, r, policy, bodies)
    var left := motion - (p - a)
    if left.length_squared() < 0.0001:
        return p
    for body in bodies:
        var normal: Vector2 = body.pos.direction_to(p)
        if p.distance_to(body.pos) <= r + body.radius + 0.03 and left.dot(normal) < 0:
            return sweep(p,left.slide(normal),r,policy,bodies)
    var x := sweep(p, Vector2(left.x, 0), r, policy, bodies)
    var y := sweep(p, Vector2(0, left.y), r, policy, bodies)
    return x if x.distance_squared_to(p) > y.distance_squared_to(p) else y

func _grid(r: float, policy: String) -> AStarGrid2D:
    var key := policy + str(r)
    if grids.has(key):
        return grids[key]
    var grid := AStarGrid2D.new()
    grid.region = Rect2i(Vector2i.ZERO, Vector2i(bounds.size / cell) + Vector2i.ONE)
    grid.offset = bounds.position
    grid.cell_size = Vector2.ONE * cell
    grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
    grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
    grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
    grid.update()
    for x in grid.region.size.x:
        for y in grid.region.size.y:
            var id := Vector2i(x,y)
            if not legal(grid.get_point_position(id), r + 0.01, policy):
                grid.set_point_solid(id)
    grids[key] = grid
    return grid

func _nearest(grid: AStarGrid2D, p: Vector2, r: float, avoid_door: bool) -> Vector2i:
    var center := Vector2i(((p - bounds.position) / cell).round())
    var best := Vector2i(-1,-1)
    var distance := INF
    for x in range(center.x - 2, center.x + 3):
        for y in range(center.y - 2, center.y + 3):
            var id := Vector2i(x,y)
            if grid.region.has_point(id) and not grid.is_point_solid(id):
                var q := grid.get_point_position(id)
                if p.distance_squared_to(q) < distance and obstruction(p,q,r,avoid_door) == INF:
                    distance = p.distance_squared_to(q)
                    best = id
    return best

func waypoint(a: Vector2, b: Vector2, r: float, policy := "") -> Vector2:
    b = limit(b, policy)
    var avoid_door := policy == PURSUIT
    if obstruction(a,b,r,avoid_door) == INF:
        return b
    var grid := _grid(r, policy)
    var start := _nearest(grid,a,r,avoid_door)
    var end := _nearest(grid,b,r,avoid_door)
    if start.x < 0 or end.x < 0:
        return a
    var path := grid.get_point_path(start,end)
    for i in range(path.size()-1,-1,-1):
        if obstruction(a,path[i],r,avoid_door) == INF:
            return path[i]
    return a

func path_distance(a: Vector2,b: Vector2,r: float) -> float:
    if obstruction(a,b,r)==INF:
        return a.distance_to(b)
    var grid:=_grid(r,"")
    var first:=_nearest(grid,a,r,false)
    var last:=_nearest(grid,b,r,false)
    if first.x<0 or last.x<0:
        return INF
    var path:=grid.get_point_path(first,last)
    if path.is_empty():
        return INF
    var total:=0.0
    for p in path:
        total+=a.distance_to(p)
        a=p
    return total+a.distance_to(b)
