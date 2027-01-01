-- kordoc 풀 LB 의 /health·/v1/health 를 LB 가 직접 답한다(옛 kordoc-health nginx 대체).
-- 컨트롤러가 1초마다 쓰는 합산 JSON(/health/health.json — 폴더째 읽기 전용 마운트, 컨트롤러는 임시 파일을 만들어 이름을 바꿔치기해 쓴다)을 그대로 돌려준다.
-- 파일이 없거나·ts(쓴 시각, epoch 초)가 없거나·오래됐거나(MAX_AGE 초)·"ok":true 가 아니면 503 — 컨트롤러가 죽었는데 옛 값이 200 으로 나가지 않게 한다.
local PATH = "/health/health.json"
local MAX_AGE = 30

local function reply(applet, code, body)
  applet:set_status(code)
  applet:add_header("content-type", "application/json")
  applet:add_header("cache-control", "no-store")
  applet:add_header("content-length", tostring(#body))
  applet:start_response()
  if applet.method ~= "HEAD" then applet:send(body) end
end

core.register_service("kordoc_health", "http", function(applet)
  local f = io.open(PATH, "r")
  if not f then return reply(applet, 503, '{"ok":false,"status":"no-health-file","lb":true}') end
  local body = f:read("*a"); f:close()
  local ts = tonumber(string.match(body, '"ts"%s*:%s*(%d+)'))
  if not ts then return reply(applet, 503, '{"ok":false,"status":"no-timestamp","lb":true}') end
  local age = os.time() - ts
  if age > MAX_AGE then return reply(applet, 503, string.format('{"ok":false,"status":"stale","age":%d,"lb":true}', age)) end
  if not string.find(body, '"ok"%s*:%s*true') then return reply(applet, 503, body) end
  return reply(applet, 200, body)
end)
