-- 薄荷拼音语言模型自检
-- 作者：[Mintimate](https://github.com/Mintimate)
--
-- 使用方法
--   在中文模式下输入 /mx，检查当前方案的语言模型并显示文件名，按 Esc 退出。
--   修改 grammar/language 或更换模型文件后，请重新部署再查。
--
-- 接入其他拼音方案时，在 engine/translators 的 script_translator 后添加
--   - lua_translator@*model_status
-- 自检翻译器沿用主翻译器的 dictionary 和 prism，并禁用用户词典。
-- 若主翻译器未指定 prism，可省略该项。以下是小鹤双拼方案的顶层配置。
--   model_status: {dictionary: rime_mint, prism: double_pinyin_flypy, enable_user_dict: false}

local M = {}

-- librime 的 Poet 逐词累加词条权重与语法分。缺少 Octagram 或未命中
-- 模型时，每个词的语法分是常数。比较均值，无需写死不同版本的常数。
-- 参见 librime 的 gear/poet.cc、gear/grammar.h 和 Octagram::Query。
local function grammar_score(translator, code)
    local segment = Segment(0, #code)
    segment.tags = Set{"abc"}
    local result = translator:query(code, segment)
    if not result then return end
    for cand in result:iter() do
        local genuine = cand:get_genuine()
        -- 整句已收录为词条时，没有可供比较的造句分。
        if genuine:get_dynamic_type() ~= "Sentence" then return end
        local sentence = genuine:to_sentence()
        local entries = sentence.entrys -- librime-lua API 的原始拼写
        if #entries < 2 then return end
        local score = sentence.weight
        for _, entry in ipairs(entries) do
            score = score - entry.weight
        end
        return score / #entries
    end
end

local function model_scored(engine)
    -- 自检使用独立的翻译器，不读写用户词典，不模拟按键或上屏。
    local config = engine.schema.config
    if config:get_bool("model_status/enable_user_dict") ~= false then return false end
    local translator = Component.ScriptTranslator(engine, "model_status", "script_translator")
    local first
    -- 选用全拼、双拼均可直接输入的音节，备用短句用于兼容词库更新。
    for _, code in ipairs({"taqunali", "wobuleyi", "wobukeqi", "wobulini"}) do
        local score = grammar_score(translator, code)
        if score then
            if first and math.abs(score - first) > 0.0001 then return true end
            first = score
        end
    end
    return false
end

local function diagnose(engine, filename)
    -- 旧版 Lua 绑定可能没有 ScriptTranslator 或 Sentence 接口。
    local ok, scored = pcall(model_scored, engine)
    if ok and scored then return "语言模型已生效" end

    -- 文件可读只能辅助排错，不能证明引擎已经加载了模型。
    if io and io.open and rime_api and rime_api.get_user_data_dir and rime_api.get_shared_data_dir then
        local file = io.open(rime_api.get_user_data_dir() .. "/" .. filename, "rb")
                  or io.open(rime_api.get_shared_data_dir() .. "/" .. filename, "rb")
        if not file then return "模型文件缺失或不可读" end
        local magic = "Rime::Grammar/"
        local header = file:read(#magic)
        file:close()
        if header ~= magic then return "模型文件格式异常" end
    end
    if not ok then return "当前环境无法验证语言模型" end
    return "模型未确认，请检查 Octagram"
end

function M.func(input, segment, env)
    if input ~= "/mx" or segment.start ~= 0 then return end
    -- 翻译器收到的 segment 是只读的。只写当前输入段的空提示，不产生候选。
    local ctx = env.engine.context
    if ctx.input ~= input or ctx.composition:empty() then return end
    local current = ctx.composition:back()
    if current.start ~= segment.start or current.prompt ~= "" then return end

    local language = env.engine.schema.config:get_string("grammar/language")
    if not language or language == "" then
        current.prompt = "〔未配置语言模型〕"
        return
    end
    local filename = language .. ".gram"
    local ok, status = pcall(diagnose, env.engine, filename)
    current.prompt = "〔" .. (ok and status or "模型状态未确认") .. " · " .. filename .. "〕"
end

return M
