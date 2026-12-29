# Reads and writes Paradox script for the generators in support-scripts.

module ScriptGeneration

export ScriptError, fail
export Node, Scalar, Block, Field, parse_script
export always, index_fields, field, block_field, bool_field
export node, set, block, body
export Definition, render, localized_keys

const BOM = '\ufeff'

struct ScriptError <: Exception
    message::String
end
Base.showerror(io::IO, e::ScriptError) = print(io, e.message)

fail(message) = throw(ScriptError(message))

# ================================ Parsing ================================

struct Token
    text::String
    line::Int
end

abstract type Node end

struct Scalar <: Node
    text::String
end

struct Block <: Node
    items::Vector{Any}
end

struct Field
    key::String
    operator::String
    value::Node
    line::Int
end

Block() = Block(Any[])

const TOKEN = r"\"(?:\\.|[^\"\\])*\"|[{}]|\?=|[<>!=]=|[<>=]|[^\s{}\"=<>!?#]+"
const OPERATORS = Set(["=", "?=", "==", "!=", "<", ">", "<=", ">="])

function strip_comment(line)
    quoted = false
    for (i, c) in pairs(line)
        c == '"' && (quoted = !quoted)
        c == '#' && !quoted && return line[1:prevind(line, i)]
    end
    return line
end

function tokenize(text, file)
    tokens = Token[]
    for (number, line) in enumerate(split(lstrip(text, BOM), '\n'))
        code = strip_comment(line)
        rest = replace(code, TOKEN => "")
        isempty(strip(rest)) || fail("$file:$number: cannot read '$(strip(rest))'")
        append!(tokens, Token(m.match, number) for m in eachmatch(TOKEN, code))
    end
    return tokens
end

function parse_items(tokens, position, file; nested)
    items = Any[]
    while position <= length(tokens)
        token = tokens[position]
        if token.text == "}"
            nested || fail("$file:$(token.line): unexpected '}'")
            return items, position + 1
        elseif token.text == "{" || token.text in OPERATORS
            fail("$file:$(token.line): unexpected '$(token.text)'")
        elseif position < length(tokens) && tokens[position + 1].text in OPERATORS
            operator = tokens[position + 1].text
            value, position = parse_value(tokens, position + 2, file, token.line)
            push!(items, Field(token.text, operator, value, token.line))
        else
            push!(items, Scalar(token.text))
            position += 1
        end
    end
    nested && fail("$file: missing '}' at the end of the file")
    return items, position
end

function parse_value(tokens, position, file, line)
    position <= length(tokens) || fail("$file:$line: missing value")
    token = tokens[position]
    if token.text == "{"
        items, position = parse_items(tokens, position + 1, file; nested = true)
        return Block(items), position
    elseif token.text == "}" || token.text in OPERATORS
        fail("$file:$(token.line): unexpected '$(token.text)'")
    end
    return Scalar(token.text), position + 1
end

parse_script(text, file) = first(parse_items(tokenize(text, file), 1, file; nested = false))

# ================================ Reading fields ================================

always() = Block(Any[Field("always", "=", Scalar("yes"), 0)])

function index_fields(block, allowed, place; repeatable = Set{String}())
    fields = Dict{String, Vector{Node}}()
    for item in block.items
        item isa Field || fail("$place: unexpected value '$(item.text)'")
        item.operator == "=" || fail("$place: '$(item.key)' must use '='")
        item.key in allowed || fail("$place: unknown key '$(item.key)' on line $(item.line)")
        values = get!(fields, item.key, Node[])
        isempty(values) || item.key in repeatable || fail("$place: '$(item.key)' is defined twice")
        push!(values, item.value)
    end
    return fields
end

function field(fields, key, place, default = nothing)
    haskey(fields, key) && return only(fields[key])
    default === nothing && fail("$place: '$key' is missing")
    return default
end

function block_field(fields, key, place, default = nothing)
    value = field(fields, key, place, default)
    value isa Block || fail("$place: '$key' must be a block")
    return value
end

function bool_field(fields, key, place)
    value = field(fields, key, place, Scalar("no"))
    value isa Scalar && value.text in ("yes", "no") || fail("$place: '$key' must be yes or no")
    return value.text == "yes"
end

# ================================ Building script ================================

node(value::Node) = value
node(value::Bool) = Scalar(value ? "yes" : "no")
node(value) = Scalar(string(value))

set(key, value; operator = "=") = Field(key, operator, node(value), 0)
block(items...) = Block(Any[items...])
body(value::Block) = value.items
body(value::Scalar) = Any[set("value", value)]

struct Definition
    scopes::String
    key::String
    value::Node
end

# ================================ Writing ================================

write_node(io, value::Scalar, depth) = print(io, value.text)

function write_node(io, value::Block, depth)
    if isempty(value.items)
        print(io, "{}")
    elseif all(item -> item isa Scalar, value.items)
        print(io, "{ ", join((item.text for item in value.items), " "), " }")
    else
        println(io, "{")
        for item in value.items
            print(io, "\t"^(depth + 1))
            write_item(io, item, depth + 1)
            println(io)
        end
        print(io, "\t"^depth, "}")
    end
end

write_item(io, item::Node, depth) = write_node(io, item, depth)
function write_item(io, item::Field, depth)
    print(io, item.key, " ", item.operator, " ")
    write_node(io, item.value, depth)
end

function render(definitions)
    chunks = map(definitions) do definition
        sprint() do io
            isempty(definition.scopes) || println(io, "# ", definition.scopes)
            write_item(io, Field(definition.key, "=", definition.value, 0), 0)
        end
    end
    return BOM * join(chunks, "\n\n") * "\n"
end

function localized_keys(mod)
    keys = Set{String}()
    for (root, _, names) in walkdir(joinpath(mod, "localization", "english")), name in names
        endswith(name, ".yml") || continue
        for line in eachline(joinpath(root, name))
            m = match(r"^\s*([\w.\-]+):\d*\s*\"", line)
            m === nothing || push!(keys, m[1])
        end
    end
    return keys
end

end
