import QtQuick
import TV.UI

// The TV makes these sounds itself: coloured noise, filtered and slowly getting louder and softer.
ListTool {
    id: page
    title: "Sleep sounds"
    subtitle: App.noise ? "Choose the same sound again to stop it. It goes on in other apps and with the picture off." : "They go on all night, or until the sleep timer ends them."
    readonly property var sounds: [
        ["Rain", "cloud-rain", "anoisesrc=c=pink:a=0.5:r=48000,highpass=f=500,lowpass=f=9000,tremolo=f=0.25:d=0.15,volume=2,aformat=channel_layouts=stereo"],
        ["Waves", "waves", "anoisesrc=c=brown:a=0.9:r=48000,lowpass=f=1100,tremolo=f=0.1:d=0.85,aformat=channel_layouts=stereo"],
        ["Wind", "wind", "anoisesrc=c=pink:a=0.8:r=48000,bandpass=f=420:width_type=h:w=300,tremolo=f=0.13:d=0.7,volume=2,aformat=channel_layouts=stereo"],
        ["Fan", "fan", "anoisesrc=c=brown:a=0.8:r=48000,highpass=f=70,lowpass=f=1400,aformat=channel_layouts=stereo"],
        ["Brook", "drop", "anoisesrc=c=white:a=0.25:r=48000,bandpass=f=1500:width_type=h:w=1400,tremolo=f=2.7:d=0.25,tremolo=f=0.4:d=0.3,volume=3,aformat=channel_layouts=stereo"],
        ["Soft noise", "waveform", "anoisesrc=c=pink:a=0.4:r=48000,lowpass=f=5000,aformat=channel_layouts=stereo"]
    ]
    Repeater {
        model: page.sounds
        Line {
            required property var modelData
            icon: modelData[1]; kind: "plain"; title: modelData[0]
            value: App.noise === modelData[0] ? "Playing" : ""
            onActivated: if (App.noise === modelData[0]) App.play("stop", "", ""); else App.play("noise", modelData[0], modelData[2])
        }
    }
    Heading { text: " " }
    Line { icon: "moon"; title: "Turn the TV off later"; description: "The sleep timer, also in Quick settings"; value: (m => m > 0 ? m + " minutes" : "Off")(App.power.props.SleepTimer || 0)
           onActivated: { const all = [0, 15, 30, 45, 60, 90, 120]; App.choose("Sleep timer", all.map(m => m ? m + " minutes" : "Off"), all.indexOf(App.power.props.SleepTimer || 0), (i, o) => { if (o) App.power.call("SetSleepTimer", [all[i]], App.report) }) } }
    Line { icon: "monitor"; kind: "plain"; title: "Turn the picture off"; description: "The sound goes on. Any button brings the picture back."; onActivated: App.shell.call("ShowOverlay", ["picture-off"], App.report) }
}
