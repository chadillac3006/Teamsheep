import Foundation

/// TeamSpeak's own community servers: open to everyone and run by TeamSpeak, somewhere to try Teamsheep without a
/// server of your own. By the address or server nickname TeamSpeak's apps show for them (a nickname is looked up like
/// any typed one). Only TeamSpeak's official ones; other servers are joined by address, link or nickname.
enum CommunityServers {
    struct Server: Identifiable, Equatable {
        let address: String
        let name: String
        var id: String { address }
    }

    static let list = [
        Server(address: "ts-community", name: "Worldwide"),
        Server(address: "eu-east-1", name: "Europe East"),
        Server(address: "emea", name: "Europe, Middle East and Africa"),
        Server(address: "apac.tmspk.net", name: "Asia–Pacific"),
        Server(address: "latam.tmspk.net", name: "Latin America"),
        Server(address: "na-tmspk", name: "North America"),
    ]
}
