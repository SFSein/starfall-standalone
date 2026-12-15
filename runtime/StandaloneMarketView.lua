-- Only the operation banners are absent from the offline data. Keep the
-- shipped ShopWindow templates, transitions, hit targets and purchase dialogs.
local MarketView = {}
local installed

local function color(rgb, alpha)
  return CS.UnityEngine.Color((rgb >> 16) / 255, ((rgb >> 8) & 255) / 255, (rgb & 255) / 255, alpha or 1)
end

local function place(parent, kind, x, y, w, h)
  local gui = CS.FairyGUI
  local child = gui.UIObjectFactory.NewObject(gui.ObjectType[kind])
  child.touchable = false
  child:SetXY(x,y)
  child:SetSize(w,h)
  parent:AddChild(child)
  return child
end

local function rect(parent, x, y, w, h, rgb, alpha)
  local shade = color(rgb, alpha)
  place(parent,"Graph",x,y,w,h):DrawRect(w,h,0,shade,shade)
end

local function label(parent, text, x, y, w, h, size, rgb)
  local gui = CS.FairyGUI
  local field = place(parent,"Text",x,y,w,h)
  field.autoSize = gui.AutoSizeType.None
  field.verticalAlign = gui.VertAlignType.Middle
  local format = field.textFormat
  format.font, format.size = "SOURCEHANSANSSC-NORMAL-2", size
  field.textFormat = format
  field.color, field.singleLine, field.text = color(rgb), true, text
end

local function decorate(data, template, month, days)
  local contract = data.uid == month.id
  local button = template:GetChild(contract and "MonthBuyBtn" or "Push1Btn")
  if not button or button:GetChild("localOffer") then return end
  local gui = CS.FairyGUI
  -- The local backgrounds are 1668x1004. Without a fill mode the native
  -- loader draws outside 1028x560 and can obscure the category buttons.
  local loader = button:GetChild("PicLoader")
  loader.autoSize = false
  loader:SetSize(1028,560)
  loader.fill = gui.FillType.ScaleFree
  local panel = gui.GComponent()
  panel.name, panel.touchable = "localOffer", false
  panel:SetSize(1028,560)
  -- The MonthTime child at (55,236) continues to show the client's own
  -- remaining-days and daily-claim state above this non-interactive layer.
  button:AddChildAt(panel,button:GetChildIndex(loader)+1)
  local gold, white = 0xf6cf89, 0xfff9ee
  if contract then
    rect(panel,0,0,1028,560,0x100e13,0.46)
    local art = place(panel,"Loader",573,47,314,454)
    art.url = UIUtil.GetResUrl(month.icon)
    label(panel,"EXPLORATION    /    "..days.." DAYS",66,61,520,35,18,gold)
    label(panel,"探索合约",61,99,470,92,63,white)
    rect(panel,66,203,76,3,0xd8a35e,1)
    label(panel,"立即获得  "..month.diamond.." 源晶",66,305,475,50,31,gold)
    local herbs = tonumber(month.day_rewards[1]:match(":(%d+)$"))
    label(panel,"每日领取  "..month.day_bindDiamond.." 欧泊与 "..herbs.." 份莹草",66,360,492,44,24,white)
    rect(panel,66,443,350,62,0x442d20,0.92)
    rect(panel,66,443,350,2,0xe9ba71,1)
    label(panel,"  ¥ "..month.price.."     查看合约     ›",83,443,327,62,26,gold)
    label(panel,"单机模拟购买，不会扣款",66,509,480,32,18,white)
    label(panel,"合约说明",858,95,130,46,20,white)
  else
    rect(panel,0,455,1028,105,0x100e13,0.83)
    label(panel,"深渊凭证",46,471,280,72,42,white)
    label(panel,"完成委托，提升名望，领取本期奖励",274,478,480,60,22,gold)
    label(panel,"前往凭证    ›",797,478,226,60,26,gold)
  end
end

function MarketView.prepare(month, days, trace)
  if not UIMgr or not UIMgr.LoadPackages then return end
  -- The shop loads ShopPic. A cold visit hasn't opened PassportWindow yet.
  local window = require("ShopWindow")
  if installed == window then return end
  UIMgr:LoadPackages({"PassportPic"})
  local original = window.LoadTemplateInfo
  window.LoadTemplateInfo = function(data, template)
    original(data, template)
    local ok, reason = pcall(decorate, data, template, month, days)
    if not ok then trace("market-display-error "..tostring(reason)) end
  end
  installed = window
end

return MarketView
