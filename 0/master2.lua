--------------------------------------------------
-- 初始化
--------------------------------------------------
local config       = require("config")
local pe           = require("ccpe.pe")

local panel        = assert(peripheral.wrap(config.panel_side), "panel not found!")
local fBogey       = assert(peripheral.wrap(config.front_bogey), "fBogey not found!")
local bBogey       = assert(peripheral.wrap(config.back_bogey), "bBogey not found!")
local tBogey1      = assert(peripheral.wrap(config.trailer_bogey1), "tBogey1 not found!")
local tBogey2      = assert(peripheral.wrap(config.trailer_bogey2), "tBogey2 not found!")
local stressometer = assert(peripheral.wrap(config.stressometer), "stressometer not found!")
local mainMonitor  = assert(peripheral.wrap(config.main_monitor), "mainMonitor not found!")

local mPower       = panel.getModule("Power")
local mBrake       = panel.getModule("Brake")
local gBrake       = panel.getModule("Brake Gauge")
local mMaster      = panel.getModule("Master")
local mMode        = panel.getModule("Mode")
local mDir         = panel.getModule("Direction")
local mPBrake      = panel.getModule("Parking Brake")
local mDisp0       = panel.getModule("Display 0")
local mDisp1       = panel.getModule("Display 1")
local mDisp2       = panel.getModule("Display 2")
local mDisp3       = panel.getModule("Display 3")
local mKey         = panel.getModule("Key")
local mFill        = panel.getModule("Fuel Filler")
local mLDoors      = panel.getModule("Left Doors")
local mRDoors      = panel.getModule("Right Doors")
local iPBrake      = panel.getModule("Parking Indicator")
local iOverstress  = panel.getModule("Overstress Indicator")

rednet.open(config.modem_side or "back")
local PROTOCOL = string.format("END_TRANSFER-%s-%s", config.LOCO_TYPE, config.LOCO_ID)

local accelTable = {}
for i = 1, 15 do
    accelTable[i] = (i == 1) and 0 or (i - 1) * config.ACCEL_FACTOR
end

local STRESS_CONSTANT = 100.0 / (config.CONSIT_K and config.CONSIT_K[config.CONSIT] or 8)
local TARGET_R_RATIO  = 0.9
local limitSpeed      = config.SPEED_LIMIT / 3.6

iOverstress.setColor("red")
iPBrake.setColor("orange")
mainMonitor.clear()
mainMonitor.setTextScale(0.5)

--------------------------------------------------
-- 共享状态
--------------------------------------------------
local state = {
    running            = true,

    -- 本机
    local_started      = false,
    local_master       = 8,
    local_direction    = 0,
    local_mode         = 0,
    local_parking      = true,
    local_engine       = 15,
    local_stress       = 0,
    local_brake        = 0,
    local_left_doors   = false,
    local_right_doors  = false,
    local_filling      = false,

    -- 对端
    remote_online      = false,
    remote_started     = false,
    remote_master      = 8,
    remote_direction   = 0,
    remote_mode        = 0,
    remote_parking     = true,
    remote_engine      = 15,
    remote_stress      = 0,
    remote_brake       = 0,
    remote_left_doors  = false,
    remote_right_doors = false,
    remote_last_seen   = 0,

    -- 显示用
    current_speed      = 0,
    target_speed       = 0,
    brake              = 0,
    fuel_amount        = 0,
    fuel_name          = nil,
    fuel_ok            = true,
    fuel_error         = nil,
    max_engine_rpm     = 192,
    overstressed       = false,
    show_reason        = false,
    stop_reason        = 6
}

--------------------------------------------------
-- 工具函数
--------------------------------------------------

-- 获取当前速度
local function getCurrentSpeed()
    local v = sublevel.getLinearVelocity()
    return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
end

-- 牵引系统控制
local function computeControl(targetSpeedMS, maxRPM)
    if targetSpeedMS <= 0.01 then return 15, 0 end

    local idealRPM = targetSpeedMS * 4 / TARGET_R_RATIO
    local idealSignal = 15 - 15 * idealRPM / maxRPM
    local signal = math.max(0, math.min(14, math.floor(idealSignal + 0.5)))

    local rpm = maxRPM * (15 - signal) / 15
    local r = targetSpeedMS / (rpm * 0.25)

    if r >= 1 then
        for s = signal - 1, 0, -1 do
            rpm = maxRPM * (15 - s) / 15
            r = targetSpeedMS / (rpm * 0.25)
            if r < 1 then
                signal = s; break
            end
        end
        if r >= 1 then return 0, 128 end
    end

    local stress = STRESS_CONSTANT * r / (1 - r)
    while stress > 128 and signal > 0 do
        signal = signal - 1
        rpm = maxRPM * (15 - signal) / 15
        r = targetSpeedMS / (rpm * 0.25)
        if r >= 1 then return signal, 128 end
        stress = STRESS_CONSTANT * r / (1 - r)
    end

    stress = math.floor(stress * 2 + 0.5) / 2
    if stress < 0.5 and targetSpeedMS > 0.01 then stress = 0.5 end
    return signal, math.max(0, math.min(128, stress))
end

-- 燃油信息检测
local function getFuelInformation()
    local f0 = pe.get(config.tank_channel[1], "TankContent.Fluid")
    local f1 = pe.get(config.tank_channel[2], "TankContent.Fluid")

    local a0 = f0 and f0.amount or 0
    local a1 = f1 and f1.amount or 0
    state.fuel_amount = a0 + a1

    if state.fuel_amount <= 0 then
        state.fuel_ok    = false
        state.fuel_error = "empty"
        state.fuel_name  = nil
        return
    end

    if f0 and f1 and a0 > 0 and a1 > 0 and f0.id ~= f1.id then
        state.fuel_ok    = false
        state.fuel_error = "mismatch"
        state.fuel_name  = nil
        return
    end

    state.fuel_ok    = true
    state.fuel_error = nil
    local fuel       = (a0 > 0) and f0 or f1
    local ft         = fuel and fuel.id
    local fn         = ft and config.fuel_name[ft]
    state.fuel_name  = fn
    if fn and config.engine_rpm[fn] then
        state.max_engine_rpm = config.engine_rpm[fn]
    end
end

-- 显示器写行
local function writeLine(str, line, color)
    local w = mainMonitor.getSize()
    mainMonitor.setTextColor(color)
    mainMonitor.setCursorPos(w - string.len(str) + 1, line)
    mainMonitor.write(str)
end

-- 安全检查
local function decideCanDepart()
    state.show_reason = true
    if not state.local_started then state.stop_reason = 0; return false end
    if not state.remote_online or not state.remote_started then state.stop_reason = 1; return false end
    if state.local_master ~= 15 and state.remote_master ~= 15 then state.stop_reason = 2; return false end
    if state.local_master == 15 and state.local_mode == 3 then state.stop_reason = 9; return false end
    if state.local_master == 15 and state.remote_master == 15 then state.stop_reason = 5; return false end
    if state.local_left_doors or state.local_right_doors then state.show_reason = false; return false end
    if not state.fuel_ok then
        state.stop_reason = (state.fuel_error == "empty") and 7 or 8
        return false
    end

    local a, b = state.local_mode, state.remote_mode
    if a == b then state.stop_reason = 3; return false end
    if a == 1 and b ~= 3 then state.stop_reason = 4; return false end
    if b == 1 and a ~= 3 then state.stop_reason = 4; return false end
    if a == 3 and b ~= 1 and b ~= 2 then state.stop_reason = 6; return false end
    if b == 3 and a ~= 1 and a ~= 2 then state.stop_reason = 6; return false end

    state.show_reason = false
    return true
end

--------------------------------------------------
-- 协程 1：主控
--------------------------------------------------
local function controlLoop()
    local lastTime = os.clock()
    local targetSpeed, lastTargetSpeed = 0, 0
    local lastPower, isBraking, cutPower = 0, false, false

    while state.running do
        local now = os.clock()
        local dt = math.min(now - lastTime, 1)
        lastTime = now

        -- 速度
        local currentSpeed = getCurrentSpeed()
        state.current_speed = currentSpeed

        -- 读面板
        if not mKey.keyInserted() or not mKey.keyTurned() then
            state.local_started = false
            state.local_master = 8
            state.local_mode = 0
            state.local_direction = 0
            state.local_power, state.local_brake = 0, 15
            state.local_parking = true
        else
            state.local_started = true
            state.local_master = mMaster.getAnalog()
            if mMode.getAnalog() == 15 then
                state.local_mode = 1
            elseif mMode.getAnalog() == 8 then
                state.local_mode = 2
            elseif mMode.getAnalog() == 0 then
                state.local_mode = 3
            end
            if state.local_master == 8 then
                if state.remote_master == 15 then
                    state.local_power, state.local_brake, state.local_parking = 0, 0, state.remote_parking
                else
                    state.local_power, state.local_brake, state.local_parking = 0, 15, true
                end
            elseif state.local_master == 0 then
                state.local_power, state.local_brake, state.local_parking = 0, 0, false
            elseif state.local_master == 15 then
                state.local_power, state.local_brake = mPower.getValue(), mBrake.getValue()
            end
        end

        -- 换向
        local d = mDir.getAnalog()
        state.local_direction = (d == 15) and 1 or (d == 0) and -1 or 0

        -- 驻车
        if state.local_master == 15 then
            if mPBrake.getAnalog() == 8 then
                state.local_parking = false
            elseif mPBrake.getAnalog() == 0 then
                state.local_parking = true
            elseif mPBrake.getAnalog() == 15 and state.local_master == 15 then
                if currentSpeed < 0.1 and mBrake.getValue() > 0 then
                    state.local_parking = true
                else
                    state.local_parking = false
                end
            end
        end

        -- 发车检查
        if not decideCanDepart() then
            state.local_parking = true
        end

        -- 角色判定
        local isLeader   = (state.local_master == 15)
        local isFollower = (state.local_master == 8 and state.remote_master == 15)
        local isTrailer  = (state.local_master == 0)
        local isParking  = (state.local_master == 8 and state.remote_master ~= 15)

        -- 动力控制
        local engineSignal, currentStress
        if isLeader then
            -- 本端主控
            local power = state.local_power or 0
            local brake = state.local_brake or 0
            if brake > 0 or state.local_parking then
                targetSpeed = 0
                cutPower = true
                isBraking = true
            else
                if isBraking then
                    targetSpeed = currentSpeed; isBraking = false
                end
                if power == 0 then
                    cutPower, targetSpeed = true, 0
                elseif power == 1 then
                    cutPower, targetSpeed = false, lastTargetSpeed
                else
                    cutPower = false
                    targetSpeed = targetSpeed + (accelTable[power] or 0) * dt
                    if targetSpeed > limitSpeed then targetSpeed = limitSpeed end
                end
                if lastPower == 0 and power > 0 then targetSpeed = currentSpeed end
                lastPower = power
            end
            lastTargetSpeed = targetSpeed
            state.target_speed = targetSpeed
            if cutPower or state.local_direction == 0 or state.local_parking then
                engineSignal, currentStress = 15, 0
            else
                engineSignal, currentStress = computeControl(targetSpeed, state.max_engine_rpm)
                currentStress = currentStress * state.local_direction
            end
        elseif isFollower then
            -- 镜像对端
            engineSignal  = state.remote_engine or 15
            currentStress = -(state.remote_stress or 0)
        else
            -- 拖车
            engineSignal, currentStress = 15, 0
        end


        -- 刹车控制
        local brakeSource
        if isLeader then
            brakeSource = state.local_brake or 0
        else
            brakeSource = state.remote_brake or 0
        end
        state.brake = brakeSource

        local fStrength, bStrength, tStrength, fBrake, bBrake, tBrake
        if state.local_parking or isParking then
            fStrength, bStrength, tStrength = 1, 1, 1
        else
            local lv = math.max(0, math.min(15, math.floor(brakeSource + 0.5)))
            fStrength, bStrength, tStrength = table.unpack(config.brake_curve[lv])
        end

        if isLeader then
            fBrake, bBrake, tBrake = fStrength, bStrength, tStrength
        elseif isFollower then
            fBrake, bBrake, tBrake = bStrength, bStrength, tStrength
        else
            fBrake, bBrake, tBrake = tStrength, tStrength, tStrength
        end

        fBogey.setBrakeStrengthOverride(fBrake)
        bBogey.setBrakeStrengthOverride(bBrake)
        tBogey1.setBrakeStrengthOverride(tBrake)
        tBogey2.setBrakeStrengthOverride(tBrake)

        -- 加油
        local filling = state.local_started and state.local_parking and mFill.getState()
        if filling then
            engineSignal, currentStress = 0, 0
            redstone.setOutput(config.connector_side, true)
        else
            redstone.setOutput(config.connector_side, false)
        end
        state.local_filling = filling and true or false

        -- 更新 state
        state.local_engine = engineSignal
        state.local_stress = currentStress
        if state.local_mode == 2 or (state.local_mode == 3 and state.remote_mode ~= 2) then
            state.local_left_doors  = mLDoors.getState()
            state.local_right_doors = mRDoors.getState()
        else
            state.local_left_doors  = state.remote_right_doors
            state.local_right_doors = state.remote_left_doors
        end

        -- 输出
        redstone.setAnalogOutput(config.engine_side, engineSignal)
        fBogey.setMaxStress(-currentStress)
        bBogey.setMaxStress(currentStress)
        redstone.setOutput(config.left_doors, state.local_left_doors)
        redstone.setOutput(config.right_doors, state.local_right_doors)

        sleep(0.05)
    end
end

--------------------------------------------------
-- 协程 2：燃料查询
--------------------------------------------------
local function fuelLoop()
    while state.running do
        getFuelInformation()
        sleep(1.0)
    end
end

--------------------------------------------------
-- 协程 3：显示
--------------------------------------------------
local function displayLoop()
    local function showPanel()
        gBrake.setAnalog(state.local_parking and 15 or state.brake)
        mDisp0.setDisplay(string.format("%.1f", state.target_speed * 3.6))
        mDisp1.setDisplay(string.format("%.0f", state.current_speed * 3.6))
        mDisp2.setDisplay(string.format("%.0f", state.fuel_amount / 10))
        iOverstress.setState(state.overstressed)
        iPBrake.setState(state.local_parking)
    end

    local function showMonitor()
        local mon = mainMonitor
        local w, h = mon.getSize()
        local spd = state.current_speed
        local spdColor = colors.gray
        if spd > 0 then
            if spd > limitSpeed then
                spdColor = colors.red
            elseif spd >= limitSpeed * 0.9 then
                spdColor = colors.orange
            elseif spd >= limitSpeed * 0.7 then
                spdColor = colors.yellow
            elseif spd > 0.5 then
                spdColor = colors.green
            end
        end
        local fuelColor = colors.orange
        if state.fuel_amount > 44800 then
            fuelColor = colors.green
        elseif state.fuel_amount > 11200 then
            fuelColor = colors.yellow
        elseif state.fuel_amount > 5600 then
            fuelColor = colors.orange
        end

        mon.setBackgroundColor(colors.black)
        mon.setTextColor(colors.gray)
        mon.clear()
        mon.setCursorPos(1, 1); mon.write("LOCO")
        mon.setCursorPos(1, 2); mon.write("Limit")
        mon.setCursorPos(1, 3); mon.write("Speed")
        mon.setCursorPos(1, 4); mon.write("Fuel")
        mon.setCursorPos(1, 5); mon.write("Eff")
        writeLine(string.format("%s-%s", config.LOCO_TYPE, config.LOCO_ID), 1, colors.white)
        writeLine(tostring(config.SPEED_LIMIT), 2, colors.red)
        writeLine(string.format("%.1f", spd * 3.6), 3, spdColor)
        writeLine(string.format("%dmB", state.fuel_amount), 4, fuelColor)
        writeLine(string.format("%.1f%%", stressometer.getStress() / stressometer.getStressCapacity() * 100), 5,
            colors.white)

        if state.show_reason then
            mon.setBackgroundColor(colors.red)
            mon.setTextColor(colors.white)
            mon.setCursorPos(1, h - 1)
            mon.write(config.stop_reasons[state.stop_reason])
        end

        local text, bg, fg
        if state.overstressed then
            text, bg, fg = table.unpack(config.display_status[1])
        elseif state.local_filling then
            text, bg, fg = table.unpack(config.display_status[2])
        elseif state.local_left_doors or state.local_right_doors then
            text, bg, fg = table.unpack(config.display_status[6])
        elseif state.local_parking then
            text, bg, fg = table.unpack(config.display_status[7])
        else
            text, bg, fg = table.unpack(config.display_status[8])
        end

        local timeText = textutils.formatTime(os.time(), true)
        mon.setCursorPos(1, h)
        mon.setBackgroundColor(bg)
        mon.setTextColor(bg)
        mon.write(string.rep(" ", w))
        if text ~= "" then
            mon.setCursorPos(1, h)
            mon.setTextColor(fg)
            mon.write(text)
        end
        local tx = w - string.len(timeText) + 1
        if tx > 1 then
            mon.setCursorPos(tx, h)
            mon.setTextColor(text ~= "" and fg or colors.lightGray)
            mon.write(timeText)
        end
        mon.setBackgroundColor(colors.black)
        mon.setTextColor(colors.gray)
    end

    while state.running do
        state.overstressed = stressometer.isOverstressed()
        showPanel()
        showMonitor()
        sleep(0.2)
    end
end

--------------------------------------------------
-- 协程 4：发送
--------------------------------------------------
local function commSendLoop()
    while state.running do
        rednet.send(config.another_end, {
            -- 模式
            started     = state.local_started,
            master      = state.local_master,
            mode        = state.local_mode,
            -- 驱动
            parking     = state.local_parking,
            direction   = state.local_direction,
            engine      = state.local_engine,
            stress      = state.local_stress,
            brake       = state.local_brake,
            -- 门控
            left_doors  = state.local_left_doors,
            right_doors = state.local_right_doors,
        }, PROTOCOL)
        sleep(0.2)
    end
end

--------------------------------------------------
-- 协程 5：接收
--------------------------------------------------
local function commRecvLoop()
    while state.running do
        local id, msg = rednet.receive(PROTOCOL, 0.3)
        if id == config.another_end and msg then
            state.remote_online      = true
            state.remote_last_seen   = os.clock()
            state.remote_started     = msg.started
            state.remote_master      = msg.master
            state.remote_mode        = msg.mode
            state.remote_parking     = msg.parking
            state.remote_engine      = msg.engine
            state.remote_stress      = msg.stress
            state.remote_brake       = msg.brake
            state.remote_left_doors  = msg.left_doors
            state.remote_right_doors = msg.right_doors
        else
            state.remote_online = false
        end
    end
end

--------------------------------------------------
-- 启动
--------------------------------------------------
local ok, err = pcall(parallel.waitForAny,
    controlLoop, displayLoop, commSendLoop, commRecvLoop, fuelLoop)
if not ok then
    print("协程崩溃: " .. tostring(err))
    state.running = false
    fBogey.setBrakeStrengthOverride(1)
    bBogey.setBrakeStrengthOverride(1)
end
