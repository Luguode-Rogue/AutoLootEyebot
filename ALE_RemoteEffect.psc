Scriptname ALE_RemoteEffect extends ActiveMagicEffect

Event OnEffectStart(Actor akTarget, Actor akCaster)
    if akTarget != Game.GetPlayer()
        return
    endif
    ; Replace exactly the one aid item used, even if the menu is already open.
    Form device = Game.GetFormFromFile(0x808, "AutoLootEyebot.esp")
    akTarget.AddItem(device, 1, true)
    ALE_Logistics controller = Game.GetFormFromFile(0x805, "AutoLootEyebot.esp") as ALE_Logistics
    controller.Stage("remote used")
    controller.OpenMenu()
EndEvent
