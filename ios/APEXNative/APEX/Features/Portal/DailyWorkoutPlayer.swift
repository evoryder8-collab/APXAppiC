import SwiftUI

/// One of the day's planned workouts in its player, as the Simple page and an order from outside the app open it.
struct DailyWorkoutPlayer: View {
    @Environment(AppSession.self) private var session
    let dayID: UUID?
    /// The day of the page. The workout is saved under the day it is done.
    let date: String
    let lite: Bool
    let close: () -> Void

    var body: some View {
        if let dayID, let plan = session.trainingSchedule(on: date).plans(in: session.data, on: date, lite: lite)
            .first(where: { $0.programDay?.id == dayID }), let day = plan.programDay,
           let slug = session.data.programs.first(where: { $0.id == day.programID && $0.userID == day.userID })?.slug,
           SimpleHomeLogic.canPresentGuidedWorkout(
            slug: slug,
            policy: session.coachClientPolicy,
            capabilities: session.coachContext.capabilities
           ), case let exercises = session.workoutExercises(for: dayID, lite: lite, on: date), !exercises.isEmpty || plan.hasWalkOnly {
            if slug == "custom", day.sessionMode == WorkoutSessionMode.tracked.rawValue,
               session.dailyTrainingSessions(on: date).first(where: { $0.id == dayID })?.resumeLite == nil {
                TrackedWorkoutView(day: day, exercises: exercises, accent: APEXColor.teal, lite: lite, date: session.performedDay(for: date))
            } else {
                WorkoutPlayerView(
                    day: day, exercises: exercises, accent: APEXColor.teal, lite: lite, date: session.performedDay(for: date),
                    warmupText: plan.warmup, warmupDuration: plan.warmupDuration
                )
            }
        } else {
            // The day was removed or emptied under an open workout: close, never a blank screen with no way out.
            Color.clear.onAppear(perform: close)
        }
    }
}
