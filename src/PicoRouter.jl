module PicoRouters

@enum NodeType::UInt8 STATIC = 1 PARAM = 2 WILDCARD = 3

mutable struct Node
    part::Vector{UInt8}
    type::NodeType
    children::Vector{Node}
    handler::Any
    param_name::String
    function Node(part::Vector{UInt8}, type::NodeType)
        param = type == PARAM ? String(part[2:end]) : ""
        new(part, type, Node[], nothing, param)
    end
end

mutable struct PicoRouter
    root::Node
    PicoRouter() = new(Node(UInt8[], STATIC))
end

function add_route!(r::PicoRouter, path::String, handler)
    segments = split(path, '/')
    current = r.root
    for segment in segments
        if isempty(segment)
            continue
        end
        seg_bytes = Vector{UInt8}(segment)
        match_idx = 0
        for (i, child) in enumerate(current.children)
            if (child.type == STATIC && child.part == seg_bytes) ||
               (child.type == PARAM && startswith(segment, ":"))
                match_idx = i
                break
            end
        end
        if match_idx > 0
            current = current.children[match_idx]
        else
            type = startswith(segment, ":") ? PARAM : STATIC
            new_node = Node(seg_bytes, type)
            push!(current.children, new_node)
            current = new_node
        end
    end
    current.handler = handler
    return r
end

struct RouteMatch
    handler::Any
    params::Vector{Pair{String,SubString{String}}}
    status::Int
end

function match_route(r::PicoRouter, raw_path::AbstractString)::RouteMatch
    current = r.root
    params = Pair{String,SubString{String}}[]
    path_len = ncodeunits(raw_path)
    cursor = 1
    if path_len > 0 && raw_path[1] == '/'
        cursor += 1
    end
    while cursor <= path_len
        next_slash = findnext(==('/'), raw_path, cursor)
        end_idx = isnothing(next_slash) ? path_len : next_slash - 1
        segment_len = end_idx - cursor + 1
        if segment_len == 0
            cursor = end_idx + 2
            continue
        end
        match_found = false
        for child in current.children
            if child.type == STATIC
                if length(child.part) == segment_len
                    is_eq = true
                    for k in 1:segment_len
                        if child.part[k] != codeunits(raw_path)[cursor+k-1]
                            is_eq = false
                            break
                        end
                    end
                    if is_eq
                        current = child
                        match_found = true
                        break
                    end
                end
            elseif child.type == PARAM
                val = SubString(raw_path, cursor, end_idx)
                push!(params, child.param_name => val)
                current = child
                match_found = true
                break
            end
        end
        if !match_found
            return RouteMatch(nothing, params, 404)
        end
        cursor = end_idx + 2
    end
    if isnothing(current.handler)
        return RouteMatch(nothing, params, 404)
    end
    return RouteMatch(current.handler, params, 200)
end

end # module



using .PicoRouters

pico_router = PicoRouters.PicoRouter()

hello_handler() = "Hello World"
user_handler(id) = "User $id"
static_file_handler() = "File Content"

PicoRouters.add_route!(pico_router, "hello", hello_handler)
PicoRouters.add_route!(pico_router, "users/:id", user_handler)
PicoRouters.add_route!(pico_router, "users/:id/update/:action", user_handler)

println("--- Testing ---")

m1 = PicoRouters.match_route(pico_router, "hello")
println("GET /hello -> Status: $(m1.status) (Expected 200)")

m2 = PicoRouters.match_route(pico_router, "users/12345")
println("GET /users/12345 -> Status: $(m2.status), Params: $(m2.params)")

m3 = PicoRouters.match_route(pico_router, "/users/99/update")
println("POST /users/99/update -> Status: $(m3.status), Params: $(m3.params)")

m4 = PicoRouters.match_route(pico_router, "/users/123/delete")
println("GET /users/123/delete -> Status: $(m4.status) (Expected 404)")

m5 = PicoRouters.match_route(pico_router, "/users/99/update/activate")
println("POST /users/99/update/activate -> Status: $(m5.status), Params: $(m5.params)")

using BenchmarkTools

@benchmark PicoRouters.match_route(pico_router, "/users/12345")
@benchmark PicoRouters.match_route(pico_router, "/users/99/update/activate")
