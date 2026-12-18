import SwiftUI
import WidgetKit
import ActivityKit

@main struct LiveJourney: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: JourneyStatus.self) { context in
            HStack {
                Image(systemName:"location.north.circle.fill").font(.largeTitle).foregroundStyle(.purple)
                VStack(alignment:.leading) {
                    Text("Atlas • \(context.state.mode)").bold()
                    Text("\(context.state.points) route points").font(.caption)
                }
                Spacer()
                Text(context.attributes.started,style:.timer).monospacedDigit().frame(width:90)
            }.padding().activityBackgroundTint(Color(white:0.1)).foregroundStyle(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label("Atlas", systemImage:"location.fill") }
                DynamicIslandExpandedRegion(.trailing) { Text(context.state.mode) }
                DynamicIslandExpandedRegion(.bottom) { Text(context.attributes.started,style:.timer).monospacedDigit() }
            } compactLeading: { Image(systemName:"location.fill").foregroundStyle(.purple) }
              compactTrailing: { Text(context.attributes.started,style:.timer).frame(width:48) }
              minimal: { Image(systemName:"location.fill") }
        }
    }
}
