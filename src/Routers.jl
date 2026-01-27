module Routers

struct Response
    code::Int
    headers::String
    body::String
end

struct Request
    id::String
    method::Symbol
    uri::String
end

struct IdRequest
    id::String
    payload::Request
end

struct IdResponse
    id::String
    payload::Response
end

abstract type Route end

mutable struct Node <: Route
    static::Dict{String,Node}                # static children
    dynamic::Union{Nothing,Node}             # parameter child
    param::Union{Nothing,String}             # parameter name
    handlers::Dict{Symbol,Function}          # HTTP verb → handler
    Node() = new(Dict{String,Node}(), nothing, nothing, Dict{Symbol,Function}())
end

struct Fixed <: Route
    handlers::Dict{Symbol,Function}
    Fixed() = new(Dict{Symbol,Function}())
end

struct Router
    node::Node
    fixed::Dict{String,Fixed}
    Router() = new(Node(), Dict{String,Fixed}())
end

struct Matched
    handler::Dict{Symbol,Function}
    params::Dict{String,String}
end

function match_route(router::Router, method::Symbol, path::AbstractString)
    # Check fixed routes first
    if (route = get(router.fixed, path, nothing)) !== nothing
        return Matched(route.handlers, Dict{String,String}())
    end
    # Check dynamic routes
    segments = split(path, '/'; keepempty=false)
    params = Dict{String,String}()
    sizehint!(params, 4)
    return _match(router.node, segments, 1, method, params)
end

@inline function _match(node::Node, segments::Vector{<:AbstractString}, idx::Integer, method::Symbol, params::Dict{String,String})
    # Base case: reached end of path
    if idx > length(segments)
        return isempty(node.handlers) ? nothing : Matched(node.handlers, params)
    end
    seg = segments[idx]
    next_idx = idx + 1
    # Try static first
    if (static_node = get(node.static, seg, nothing)) !== nothing
        result = _match(static_node, segments, next_idx, method, params)
        result !== nothing && return result
    end
    # Try dynamic
    if (dyn = node.dynamic) !== nothing
        param_name = dyn.param
        had_value = haskey(params, param_name)
        old_value = had_value ? params[param_name] : ""
        params[param_name] = seg
        result = _match(dyn, segments, next_idx, method, params)
        result !== nothing && return result
        # Backtrack
        had_value ? (params[param_name] = old_value) : delete!(params, param_name)
    end
    return nothing
end

function execute_handler(router::Router, request::IdRequest)
    if (matched = match_route(router, request.payload.method, request.payload.uri)) === nothing
        return IdResponse(request.id, Response(404, "Content-Type: text/plain\r\n", "404 Not Found"))
    end
    if (handler = get(matched.handler, request.payload.method, nothing)) === nothing
        return IdResponse(request.id, Response(405, "Content-Type: text/plain\r\n", "405 Method Not Allowed"))
    end
    try
        return IdResponse(request.id, handler(request.payload, matched.params))
    catch e
        @error "Route handler failed to execute" exception = (e, catch_backtrace())
        return IdResponse(request.id, Response(500, "Content-Type: text/plain\r\n", "500 Internal Server Error"))
    end
end

const VALID_METHODS = Set([:get, :post, :put, :delete])

function route!(router::Router, method::Symbol, path::AbstractString, handler::Function)
    if method ∉ VALID_METHODS
        error("Invalid HTTP method: $method")
    end
    if !occursin(':', path)
        if !haskey(router.fixed, path)
            router.fixed[path] = Fixed()
        end
        router.fixed[path].handlers[method] = handler
        return router
    end
    segments = eachsplit(path, '/'; keepempty=false)
    node = router.node
    for seg in segments
        if startswith(seg, ':')
            param = seg[2:end]
            # Create or validate dynamic child
            if (dyn = node.dynamic) === nothing
                dyn = Node()
                dyn.param = param
                node.dynamic = dyn
            elseif dyn.param != param
                error("Parameter conflict: :$param vs existing :$(dyn.param)")
            end
            node = dyn
        else
            # Static segment
            if (child = get(node.static, seg, nothing)) === nothing
                child = Node()
                node.static[seg] = child
            end
            node = child
        end
    end
    # Attach handler at final node
    node.handlers[method] = handler
    return router
end

function (@main)(args::Vector{String})::Cint
    router = Router()
    hello(req::Request, params::Dict{String,String}) = Response(200, "Content-Type: text/plain\r\n", "Hello, World!")
    users(req::Request, params::Dict{String,String}) = Response(200, "Content-Type: text/plain\r\n", "User ID: $(params["id"])")
    route!(router, :get, "/hello", hello)
    route!(router, :get, "/users/:id", users)
    matched = match_route(router, :get, "/users/1235")
    if matched !== nothing
        println(Core.stdout, "Matched user route successfully")
        println(Core.stdout, join(values(matched.params), ", "))
    end
    return 0
end

end # module Routers


# juliac --experimental --trim --output-exe router router.jl
# julia +release --project=. -e 'using JuliaC; JuliaC.main(ARGS)' -- --output-exe router --bundle build --trim=safe --experimental --verbose .
# strip build/bin/router && strip build/lib/julia/*.so


## Examples

# using .Routers

# router = Routers.Router()

# Routers.route!(router, :get, "/hello", (req, params) -> Response(200, "Content-Type: text/plain\r\n", "Hello, World!"))
# Routers.route!(router, :get, "/users/:id", (req, params) -> Response(200, "Content-Type: text/plain\r\n", "User ID: $(params["id"])"))
# Routers.route!(router, :post, "/users/:id/update", (req, params) -> Response(200, "Content-Type: text/plain\r\n", "Updating user $(params["id"])"))
# Routers.route!(router, :get, "/users/:id/update/:action", (req, params) -> Response(200, "Content-Type: text/plain\r\n", "Updating user $(params["id"]) with action $(params["action"])"))

# using BenchmarkTools

# @benchmark Routers.match_route(router, :get, "/users/123/update/delete")
