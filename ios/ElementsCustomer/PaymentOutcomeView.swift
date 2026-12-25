import SwiftUI

struct PaymentOutcomeView: View {
    let outcome: PaymentOutcome
    let arabic: Bool
    let tickets: () -> Void
    let orders: () -> Void
    let done: () -> Void

    private var presentation: (title: String, detail: String?, symbol: String, color: Color) {
        switch outcome {
        case .paid:
            return (arabic ? "تم الدفع بنجاح" : "Payment successful",
                    arabic ? "تذاكرك جاهزة للعرض." : "Your tickets are ready to view.",
                    "checkmark", .mint)
        case .received:
            return (arabic ? "تم استلام الدفعة" : "Payment received",
                    arabic ? "ستجد تفاصيل طلبك في قسم الطلبات." : "You can find the details in Orders.",
                    "creditcard", .mint)
        case .failed:
            return (arabic ? "تعذّر الدفع" : "Payment failed",
                    arabic ? "لم يتم تأكيد أي دفعة لهذه المحاولة." : "No payment was confirmed for this attempt.",
                    "xmark", .accentColor)
        case .cancelled:
            return (arabic ? "أُلغيت عملية الدفع" : "Checkout cancelled", nil, "xmark", .secondary)
        case .expired:
            return (arabic ? "انتهت صلاحية الحجز" : "Reservation expired",
                    arabic ? "انتهت مهلة الدفع لهذا الحجز." : "The payment window has closed.",
                    "clock", .orange)
        case .refunded:
            return (arabic ? "استُردّ المبلغ" : "Payment refunded", nil, "arrow.uturn.backward", .mint)
        case .refundPending:
            return (arabic ? "الاسترداد قيد المعالجة" : "Refund pending",
                    arabic ? "تم استلام دفعتك. لا حاجة للدفع مرة أخرى." : "Your payment was received. No further payment is needed.",
                    "hourglass", .orange)
        }
    }

    var body: some View {
        let result = presentation
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Image("ElementsMark")
                        .resizable().scaledToFit().frame(width: 46, height: 46)
                        .accessibilityHidden(true)
                    Spacer(minLength: 40)
                    Image(systemName: result.symbol)
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(result.color)
                        .frame(width: 100, height: 100)
                        .background(result.color.opacity(0.12), in: Circle())
                        .overlay(Circle().strokeBorder(result.color.opacity(0.32)))
                        .accessibilityHidden(true)
                    Text(result.title)
                        .font(.title.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 24)
                    if let detail = result.detail {
                        Text(detail)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                    }
                    Spacer(minLength: 48)
                    actions
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 12)
                .frame(maxWidth: 480, minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if case .paid = outcome {
                action(arabic ? "تذاكري" : "My tickets", symbol: "ticket", primary: true, perform: tickets)
                    .accessibilityIdentifier("result.tickets")
                action(arabic ? "عرض الطلبات" : "View orders", symbol: "receipt", primary: false, perform: orders)
                    .accessibilityIdentifier("result.orders")
            } else {
                action(arabic ? "الطلبات" : "Orders", symbol: "receipt", primary: true, perform: orders)
                    .accessibilityIdentifier("result.orders")
            }
            Button(action: done) {
                Text(arabic ? "تم" : "Done")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("result.done")
        }
        .buttonStyle(.plain)
        .font(.headline)
    }

    private func action(_ title: String, symbol: String, primary: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(primary ? Color.black : Color.white)
                .background(primary ? Color.accentColor : Color(white: 0.12),
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
    }
}
