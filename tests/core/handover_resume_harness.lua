-- SPDX-License-Identifier: MIT
local SC=LivingFellows
SCBridge={}
local continued, reports, dialogs = 0, 0, 0
local stockCalls = {}
MainScreen={continueLatestSaveAux=function(fromReset, checkVersion)
    stockCalls[#stockCalls+1]={fromReset,checkVersion}
    continued=continued+1
    return 'continued'
end}
SC.Diagnostics={report=function(owner, _, message)
    assert(owner=='handover' and message=='saved successor recovery failed')
    reports=reports+1
end}
function getCore()
    return {getScreenWidth=function() return 1000 end, getScreenHeight=function() return 720 end}
end
ISModalDialog={new=function(self, x, y, width, height, text)
    assert(text:find('The saved transfer has been kept.',1,true))
    return {
        initialise=function() end,
        addToUIManager=function() dialogs=dialogs+1 end,
        setAlwaysOnTop=function() end,
    }
end}
SC.HandoverUI.installResume()
local confirmation = {}
SCBridge.resumeHandoverBeforeLoadConfirmed=function(confirmed)
    confirmation[#confirmation+1]=confirmed
    return confirmed
end
assert(MainScreen.continueLatestSaveAux()=='continued','ordinary Continue must reach stock conversion')
assert(MainScreen.continueLatestSaveAux(true,true)=='continued','an explicit stock version check must reach stock conversion')
assert(MainScreen.continueLatestSaveAux(true,false)=='continued','stock conversion acceptance must reach normal load')
assert(confirmation[1]==false and confirmation[2]==false and confirmation[3]==true,
    'only the stock callback after confirmation authorizes a conversion write')
assert(#stockCalls==3 and stockCalls[1][1]==nil and stockCalls[1][2]==nil and stockCalls[2][1]==true
    and stockCalls[2][2]==true and stockCalls[3][1]==true and stockCalls[3][2]==false,
    'original Continue arguments must reach stock unchanged')
assert(continued==3 and reports==0 and dialogs==0)
SCBridge.resumeHandoverBeforeLoadConfirmed=function() end
assert(MainScreen.continueLatestSaveAux(true,false)==nil and continued==3 and reports==1 and dialogs==1,
    'a Java exception swallowed by Kahlua must block Continue and display the recovery dialog')
SCBridge.resumeHandoverBeforeLoadConfirmed=function() error('pending snapshot refused') end
assert(MainScreen.continueLatestSaveAux(true,false)==nil and continued==3 and reports==2 and dialogs==2,
    'a visible native exception must block Continue and display the recovery dialog')
SCBridge.resumeHandoverBeforeLoadConfirmed=nil
SCBridge.resumeHandoverBeforeLoad=function(...)
    assert(select('#',...)==0,'legacy bridge expects a no-argument call')
    return false
end
assert(MainScreen.continueLatestSaveAux()=='continued' and continued==4,
    'stable callers must still load with the original no-argument bridge')

-- Quit game asks first, and the question must be above this always-on-top window.
do
    local calls,panel={},{}
    local question={setAlwaysOnTop=function(_,on) assert(on==true);calls[#calls+1]='top' end,
        bringToTop=function() calls[#calls+1]='front' end}
    ISPostDeathUI={onQuitToDesktop=function(owner) assert(owner==panel);owner.quitToDesktopDialog=question end}
    SC.HandoverUI.quit(panel)
    assert(calls[1]=='top' and calls[2]=='front','the quit question opens behind The Handover')
    -- The game asks nothing while its main menu is open.
    ISPostDeathUI.onQuitToDesktop=function() end
    SC.HandoverUI.quit({})
end
print('HANDOVER_RESUME_CONTINUE_PASS accepts booleans and rejects silent or thrown native errors')
