import SwiftUI

struct WeChatInboxView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    model.showsInbox = false
                } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("返回")
                Text("微信收件箱").font(.headline)
                Spacer()
                Toggle("在本机收件", isOn: Binding(get: { model.inboxEnabled }, set: model.setInboxEnabled))
                    .controlSize(.small)
            }
            Text(model.inboxConnectionNotice ?? "把附件发给已扫码绑定的 ClawBot。附件只保存在这台 Mac，不自动转发。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !model.weChatStatus.isOnline {
                Button("微信扫码登录") {
                    model.showsInbox = false
                    model.showsServices = true
                    model.beginWeChatLogin()
                }
            }
            if model.inboxItems.isEmpty {
                Spacer()
                Text(model.inboxEnabled ? "还没有收到附件" : "开启收件后，新附件会出现在这里")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        ForEach(model.inboxItems) { item in
                            HStack(alignment: .center, spacing: 8) {
                                Image(systemName: "doc")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name)
                                    Text(item.failure ?? (item.saved ? item.kindLabel + " · 已保存" : "等待下载"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                if item.saved {
                                    Button("Finder") { model.revealInboxItem(item) }
                                    if model.shelfEnabled {
                                        Button("入篮") { model.addInboxItemToBasket(item) }
                                    }
                                } else if item.failure != nil, item.reference != nil {
                                    Button("重试") { model.retryInboxItem(item) }.disabled(!model.inboxEnabled)
                                }
                            }
                            .controlSize(.small)
                            Divider()
                        }
                    }
                }
            }
        }
        .padding(16)
    }
}
