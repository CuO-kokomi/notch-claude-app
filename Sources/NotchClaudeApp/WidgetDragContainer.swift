import SwiftUI

// 展开态组件行：左右拖拽排序，上下拖出删除。
struct WidgetDragContainer: View {
    @ObservedObject var config: WidgetConfigurationManager
    @ObservedObject var widgetEnv: WidgetEnvironment
    @Binding var isDragging: Bool
    let titleAlignmentFor: (Int) -> Alignment

    @State private var draggingID: String?
    @State private var dragTranslation: CGFloat = 0
    @State private var dragVerticalOffset: CGFloat = 0
    @State private var swapAdjustment: CGFloat = 0
    @State private var widgetWidth: CGFloat = 0

    private var isRemoveReady: Bool {
        guard config.activeWidgetIDs.count > WidgetConfigurationManager.minWidgets else { return false }
        return abs(dragVerticalOffset) > 60
    }

    private var cardSpacing: CGFloat {
        config.activeDescriptors.count >= 8 ? 8 : 12
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: cardSpacing) {
                ForEach(Array(config.activeDescriptors.enumerated()), id: \.element.id) { index, desc in
                    let isDragTarget = draggingID == desc.id
                    desc.viewBuilder(widgetEnv, titleAlignmentFor(index))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(isDragTarget ? (isRemoveReady ? 0.15 : 0.4) : 1.0)
                        .scaleEffect(isDragTarget ? (isRemoveReady ? 0.85 : 0.95) : 1.0)
                        .overlay(
                            Group {
                                if isDragTarget && isRemoveReady {
                                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .stroke(.red.opacity(0.6), lineWidth: 2)
                                        .overlay(
                                            Image(systemName: "trash")
                                                .font(.system(size: 18, weight: .semibold))
                                                .foregroundStyle(.red.opacity(0.7))
                                        )
                                }
                            }
                        )
                        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isRemoveReady)
                        .gesture(
                            DragGesture(coordinateSpace: .global)
                                .onChanged { value in
                                    if draggingID == nil {
                                        draggingID = desc.id
                                        isDragging = true
                                        let count = CGFloat(config.activeDescriptors.count)
                                        widgetWidth = (geo.size.width - cardSpacing * (count - 1)) / count
                                        swapAdjustment = 0
                                    }
                                    dragTranslation = value.translation.width
                                    dragVerticalOffset = value.translation.height
                                    handleReorder()
                                }
                                .onEnded { _ in
                                    if isRemoveReady {
                                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                            if let id = draggingID {
                                                config.remove(id)
                                            }
                                        }
                                    }
                                    draggingID = nil
                                    isDragging = false
                                    dragTranslation = 0
                                    dragVerticalOffset = 0
                                    swapAdjustment = 0
                                }
                        )
                }
            }
        }
    }

    private func handleReorder() {
        guard let id = draggingID,
              let currentIndex = config.activeWidgetIDs.firstIndex(of: id) else { return }

        let step = widgetWidth + cardSpacing
        let effectiveOffset = dragTranslation - swapAdjustment

        if effectiveOffset > step / 2, currentIndex < config.activeWidgetIDs.count - 1 {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                config.activeWidgetIDs.move(
                    fromOffsets: IndexSet(integer: currentIndex),
                    toOffset: currentIndex + 2
                )
            }
            swapAdjustment += step
        } else if effectiveOffset < -step / 2, currentIndex > 0 {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                config.activeWidgetIDs.move(
                    fromOffsets: IndexSet(integer: currentIndex),
                    toOffset: currentIndex - 1
                )
            }
            swapAdjustment -= step
        }
    }
}
