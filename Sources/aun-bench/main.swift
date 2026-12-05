import AunCore

var timeline = Timeline()
timeline.mark("start")
timeline.mark("end")
if let d = timeline.interval(from: "start", to: "end") {
    print("aun-bench: timeline ok (\(d.milliseconds) ms)")
}
