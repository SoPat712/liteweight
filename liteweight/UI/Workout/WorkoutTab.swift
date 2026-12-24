import SwiftUI
import WorkoutDataKit

struct WorkoutTab: View {
    var onOpenCurrentWorkout: () -> Void = {}
    
    var body: some View {
        StartWorkoutView(onOpenCurrentWorkout: onOpenCurrentWorkout)
    }
}
