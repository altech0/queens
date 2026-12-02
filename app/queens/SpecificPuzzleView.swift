//
//  SpecificPuzzleView.swift
//  queens
//
//  Created by Alex on 15/04/2026.
//

import SwiftUI
import os.log

struct SpecificPuzzleView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var puzzleCode = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var loadedPuzzle: StarBattlePuzzle?
    @State private var navigateToGame = false
    
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.app.queens", category: "SpecificPuzzleView")
    
    var body: some View {
        GeometryReader { geometry in
            let isIPad = geometry.size.width > 600
            let maxContentWidth: CGFloat = isIPad ? 500 : geometry.size.width
            
            ZStack {
                AppColors.backgroundGradient(colorScheme)
                    .ignoresSafeArea()

                ScrollView {
                    HStack(spacing: 0) {
                        if isIPad { Spacer() }

                        VStack(spacing: isIPad ? 24 : 30) {
                            // Header
                            HStack {
                                Button(action: { dismiss() }) {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 20, weight: .medium))
                                        .foregroundColor(AppColors.primary(colorScheme))
                                        .frame(width: 44, height: 44)
                                }
                                Spacer()
                            }
                            .padding(.horizontal)
                            .padding(.top, 10)

                            // Title and description
                            VStack(spacing: 12) {
                                Text("Enter Puzzle Code")
                                    .font(.system(size: isIPad ? 28 : 32, weight: .medium, design: .rounded))
                                    .foregroundColor(AppColors.textPrimary(colorScheme))

                                Text("Type the puzzle number to load")
                                    .font(.system(size: isIPad ? 15 : 16, weight: .regular, design: .rounded))
                                    .foregroundColor(AppColors.textSecondary(colorScheme))
                                    .opacity(0.8)
                            }
                            .padding(.top, isIPad ? 60 : 80)

                            // Puzzle code input
                            VStack(spacing: 16) {
                                TextField("12345", text: $puzzleCode)
                                    .keyboardType(.numberPad)
                                    .font(.system(size: isIPad ? 24 : 28, weight: .medium, design: .monospaced))
                                    .foregroundColor(AppColors.textPrimary(colorScheme))
                                    .multilineTextAlignment(.center)
                                    .padding(.vertical, isIPad ? 16 : 20)
                                    .padding(.horizontal, isIPad ? 24 : 30)
                                    .background(
                                        RoundedRectangle(cornerRadius: 16)
                                            .fill(AppColors.surfaceCard(colorScheme))
                                            .shadow(color: Color.black.opacity(0.05), radius: 10, x: 0, y: 5)
                                    )
                                    .frame(maxWidth: isIPad ? 320 : 280)

                                if let error = errorMessage {
                                    Text(error)
                                        .font(.system(size: 15, weight: .medium, design: .rounded))
                                        .foregroundColor(Color(red: 0.8, green: 0.4, blue: 0.4))
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 40)
                                }
                            }

                            // Go button
                            Button(action: {
                                Task { await loadPuzzle() }
                            }) {
                                if isLoading {
                                    ProgressView()
                                        .tint(.white)
                                        .frame(maxWidth: isIPad ? 320 : 280)
                                        .padding(.vertical, isIPad ? 16 : 18)
                                } else {
                                    Text("Go")
                                        .font(.system(size: isIPad ? 18 : 20, weight: .medium, design: .rounded))
                                        .foregroundColor(.white)
                                        .frame(maxWidth: isIPad ? 320 : 280)
                                        .padding(.vertical, isIPad ? 16 : 18)
                                }
                            }
                            .background(AppColors.primaryGradient(colorScheme))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .shadow(color: AppColors.primary(colorScheme).opacity(0.3), radius: 12, x: 0, y: 6)
                            .disabled(isLoading || puzzleCode.isEmpty)
                            .opacity((isLoading || puzzleCode.isEmpty) ? 0.5 : 1.0)
                            .padding(.bottom, 40)
                        }
                        .frame(maxWidth: maxContentWidth)

                        if isIPad { Spacer() }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $navigateToGame) {
                if let puzzle = loadedPuzzle {
                    GameView(puzzle: puzzle)
                }
            }
            .onAppear {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
        }
    }
    
    /// Resolves a code against the bundled library. Everyone on a given build
    /// ships the same puzzles, so a code shared from another install opens the
    /// same board here — with no network involved.
    private func loadPuzzle() async {
        guard !puzzleCode.isEmpty else { return }

        logger.info("🎯 Looking up puzzle \(puzzleCode)")
        isLoading = true
        errorMessage = nil

        if let puzzle = BundledPuzzles.shared.puzzle(code: puzzleCode) {
            logger.info("✅ Puzzle found")
            loadedPuzzle = puzzle
            navigateToGame = true
        } else {
            // Either a typo, or a code from a build with a different library.
            logger.info("❌ Puzzle \(puzzleCode) not in library")
            errorMessage = "Puzzle not found"
        }

        isLoading = false
    }
}

#Preview {
    NavigationStack {
        SpecificPuzzleView()
            .environment(AppSettings())
    }
}
#Preview("iPad") {
    NavigationStack {
        SpecificPuzzleView()
            .environment(AppSettings())
    }
    .previewDevice(PreviewDevice(rawValue: "iPad Pro (12.9-inch) (6th generation)"))
}

