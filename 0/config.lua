local config = {
    -- 车辆信息
    LOCO_ID        = "001",
    LOCO_TYPE      = "IC01m",
    LOCO_END       = "1",
    SPEED_LIMIT    = 160,
    ACCEL_FACTOR   = 0.2,

    -- 外围设备
    panel_side     = "top",
    modem_side     = "bottom",
    main_monitor   = "monitor_0",
    head_pis       = "monitor_1",
    front_bogey    = "Simurail_PhysicsBogey_0",
    back_bogey     = "Simurail_PhysicsBogey_1",
    trailer_bogey1 = "Simurail_PhysicsBogey_2",
    trailer_bogey2 = "Simurail_PhysicsBogey_3",
    stressometer   = "Create_Stressometer_0",
    tank_channel   = { 1003, 1004 },
    another_end    = 1,

    -- 红石面
    engine_side    = "right",
    connector_side = "left",
    fcoupler_side  = "back",
    bcoupler_side  = "front",
    right_doors    = "top",
    left_doors     = "bottom",

    -- 燃料信息
    engine_rpm     = { Diesel = 192, Gasoline = 192, Biodiesel = 192, Ethanol = 192, PlantOil = 148 },
    fuel_name      = {
        ["createdieselgenerators:diesel"] = "Diesel",
        ["createdieselgenerators:gasoline"] = "Gasoline",
        ["createdieselgenerators:biodiesel"] = "Biodiesel",
        ["createdieselgenerators:ethanol"] = "Ethanol",
        ["createdieselgenerators:plantoil"] = "PlantOil",
        ["electroenergetics:plantoil"] = "PlantOil",
        ["immersiveengineering:plantoil"] = "PlantOil",
    },

    -- 显示屏状态
    display_status = {
        [1] = { "Overstress", colors.red, colors.white },
        [2] = { "Filling", colors.lime, colors.black },
        [3] = { "ATS Emerg", colors.red, colors.white },
        [4] = { "ATS Common", colors.orange, colors.black },
        [5] = { "ATS Aprch", colors.orange, colors.black },
        [6] = { "DoorsOpen", colors.blue, colors.white },
        [7] = { "Parking", colors.orange, colors.black },
        [8] = { "", colors.black, colors.gray }
    },
    stop_reasons   = {
        [0] = "Local Offline  ",
        [1] = "Remote Offline ",
        [2] = "No Controller  ",
        [3] = "Mode Duplicate ",
        [4] = "No Conductor   ",
        [5] = "Dual Driver    ",
        [6] = "Unknown        ",
        [7] = "Fuel Empty     ",
        [8] = "Fuel Mismatch  ",
        [9] = "Wrong Conductor",
    },

    -- 刹车曲线
    brake_curve    = {
        [0]  = { 0.0, 0.0, 0.0 },
        [1]  = { 0.1, 0.0, 0.0 },
        [2]  = { 0.2, 0.0, 0.0 },
        [3]  = { 0.3, 0.0, 0.0 },
        [4]  = { 0.4, 0.0, 0.0 },
        [5]  = { 0.5, 0.0, 0.0 },
        [6]  = { 0.6, 0.1, 0.0 },
        [7]  = { 0.7, 0.2, 0.0 },
        [8]  = { 0.8, 0.3, 0.0 },
        [9]  = { 0.9, 0.4, 0.0 },
        [10] = { 1.0, 0.5, 0.2 },
        [11] = { 1.0, 0.6, 0.3 },
        [12] = { 1.0, 0.7, 0.4 },
        [13] = { 1.0, 0.8, 0.6 },
        [14] = { 1.0, 0.9, 0.8 },
        [15] = { 1.0, 1.0, 1.0 }
    }
}

return config
