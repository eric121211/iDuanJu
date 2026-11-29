import SwiftUI

/// Public entry point for the football feature.
/// The app shell supplies this module its own tab NavigationStack and path;
/// football-specific screens and navigation chrome stay inside FootballLive.
struct FootballLiveModuleView: View {
    var body: some View {
        FootballLiveHomeView()
            .navigationBarBackButtonHidden(true)
            .toolbar(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}
