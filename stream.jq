# Claude Code streaming JSON parser with color output
# Usage (streaming): claude -p "prompt" --output-format stream-json 2>&1 | jq -Rrf ~/.claude-stream.jq
# Usage (file):      jq -Rsf ~/.claude-stream.jq out.json
# Debug:             ... | jq -Rrf ~/.claude-stream.jq 2>debug.log

# ANSI color codes matching Claude Code's terminal styling
def white: "\u001b[37m";
def green: "\u001b[32m";
def yellow: "\u001b[33m";
def magenta: "\u001b[35m";
def cyan: "\u001b[36m";
def red: "\u001b[31m";
def dim: "\u001b[2m";
def reset: "\u001b[0m";
def bold: "\u001b[1m";
def italic: "\u001b[3m";

# Basic markdown to ANSI conversion
def render_markdown:
  # Code blocks first (before other patterns can match inside them)
  gsub("```(?<lang>[a-z]*)\\n(?<code>[\\s\\S]*?)```"; "\(dim)[\(.lang)]\(reset)\n\(cyan)\(.code)\(reset)") |
  # Bold: **text** or __text__
  gsub("\\*\\*(?<t>[^*]+)\\*\\*"; "\(bold)\(.t)\(reset)") |
  gsub("__(?<t>[^_]+)__"; "\(bold)\(.t)\(reset)") |
  # Italic: *text* or _text_ (but not inside words)
  gsub("(?<![a-zA-Z])\\*(?<t>[^*]+)\\*(?![a-zA-Z])"; "\(italic)\(.t)\(reset)") |
  gsub("(?<![a-zA-Z])_(?<t>[^_]+)_(?![a-zA-Z])"; "\(italic)\(.t)\(reset)") |
  # Inline code: `code`
  gsub("`(?<t>[^`]+)`"; "\(cyan)\(.t)\(reset)") |
  # Headers: # text (at start of line)
  gsub("(?m)^### +(?<t>.+)$"; "\(bold)\(.t)\(reset)") |
  gsub("(?m)^## +(?<t>.+)$"; "\(bold)\(.t)\(reset)") |
  gsub("(?m)^# +(?<t>.+)$"; "\(bold)\(.t)\(reset)") |
  # Bullet points: dim the marker
  gsub("(?m)^(?<s> *)- "; "\(.s)\(dim)-\(reset) ");

def format_message:
  if .type == "assistant" then
    (.message.content // [])[] |
    if .type == "text" then
      (.text | render_markdown) + "\n"
    elif .type == "tool_use" then
      "\(dim)\(yellow)\(.name)\(reset)\(dim) \(.input | tojson)\(reset)\n"
    else empty
    end

  elif .type == "user" then
    (.message.content // [])[] |
    if .type == "text" then
      "\(bold)\(white)You:\(reset) \(.text)\n"
    elif .type == "tool_result" then
      "\(dim)\(green)\(.content[:200] | gsub("\n"; " "))\(if (.content | length) > 200 then "..." else "" end)\(reset)\n"
    else empty
    end

  elif .type == "result" then
    "\(dim)Cost: $\(.cost_usd // 0 | tostring) | Duration: \(.duration_ms // 0)ms\(reset)\n"

  elif .type == "error" then
    "\(bold)\(red)Error:\(reset) \(.error.message // "Unknown error")\n"

  else empty
  end;

# -R reads raw lines, so we need to parse JSON ourselves
# Skip empty lines and non-JSON lines, handle parse errors gracefully
if . == "" then empty
elif startswith("{") then
  try (fromjson | format_message)
  catch ("parse error: \(.)" | debug | empty)
else
  # Non-JSON line (stderr, etc) - output to stderr for debugging
  ("non-json: \(.)" | debug | empty)
end
