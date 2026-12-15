local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

local MyDashboard = WidgetContainer:extend{
    name = "mydashboard",
    is_doc_only = false,
}

function MyDashboard:init()
    self.service = require("mydashboard.service")
    self.service.init(self.path)
    Dispatcher:registerAction("mydashboard_open", {
        category = "none",
        event = "MyDashboardOpen",
        title = _("Open dashboard"),
        general = true,
    })
    self.ui.menu:registerToMainMenu(self)
end

function MyDashboard:addToMainMenu(menu_items)
    menu_items.mydashboard = {
        text = _("Dashboard"),
        sorting_hint = "more_tools",
        sub_item_table = {
            {
                text = _("Open dashboard"),
                callback = function() self:onMyDashboardOpen() end,
            },
            {
                text = _("Sync now"),
                callback = function() self.service.sync_now_with_prompt() end,
            },
            {
                text = _("Reload config file"),
                callback = function()
                    self.service.load_config()
                    self.service.schedule_poll()
                    UIManager:show(InfoMessage:new{
                        text = self.service.config_error
                            and (_("Config problem: ") .. self.service.config_error)
                            or _("Config reloaded."),
                    })
                end,
            },
        },
    }
end

function MyDashboard:onMyDashboardOpen()
    local service = self.service
    if service.widget then return true end
    if service.config_error then
        UIManager:show(InfoMessage:new{ text = _("Config problem: ") .. service.config_error })
    end
    local Dashboard = require("mydashboard.dashboard")
    service.widget = Dashboard:new{ service = service }
    UIManager:show(service.widget)
    UIManager:forceRePaint()
    service.sync_if_connected()
    return true
end

function MyDashboard:onNetworkConnected()
    self.service.sync_if_connected()
end

function MyDashboard:onResume()
    self.service.sync_if_connected()
end

return MyDashboard
