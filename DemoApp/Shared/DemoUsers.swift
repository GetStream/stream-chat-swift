//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
import StreamChat

nonisolated(unsafe) var apiKeyString = ProcessInfo.processInfo.environment["CUSTOM_API_KEY"] ?? DemoApiKeys.usEastC6.rawValue
let applicationGroupIdentifier = "group.io.getstream.iOS.ChatDemoApp"

enum DemoUserType {
    case credentials(UserCredentials)
    case anonymous
    case guest(String)
    case custom(UserCredentials?)

    var userCredentials: UserCredentials? {
        switch self {
        case .credentials(let credentials): return credentials
        case .anonymous: return nil
        case .guest: return nil
        case .custom(let credentials): return credentials
        }
    }
}

struct UserCredentials {
    let id: String
    let name: String
    let avatarURL: URL
    let token: Token
    let birthLand: String
    let customApiKey: String?

    init(
        id: String,
        name: String,
        avatarURL: URL,
        token: Token,
        birthLand: String,
        customApiKey: String? = nil
    ) {
        self.id = id
        self.name = name
        self.avatarURL = avatarURL
        self.token = token
        self.birthLand = birthLand
        self.customApiKey = customApiKey
    }

    var userInfo: UserInfo {
        .init(
            id: id,
            name: name,
            imageURL: avatarURL,
            extraData: [ChatUser.birthLandFieldName: .string(birthLand)]
        )
    }
}

// MARK: - Built-in users

extension UserCredentials {
    static var builtInUsers: [UserCredentials] {
        if apiKeyString == DemoApiKeys.usEastStaging.rawValue {
            return stagingUsers
        }
        return [
            luke,
            leia,
            hanSolo,
            lando,
            chewbacca,
            c3po,
            r2d2,
            anakin,
            obiwan,
            padme,
            quiGonJinn,
            maceWindu,
            jarJarBinks,
            darthMaul,
            countDooku,
            generalGrievous
        ]
    }

    /// Users of the US East staging app. Development tokens are disabled there.
    static var stagingUsers: [UserCredentials] {
        [
            ("alice", DemoUserTokens.stagingAlice),
            ("bob", DemoUserTokens.stagingBob),
            ("carol", DemoUserTokens.stagingCarol),
            ("dave", DemoUserTokens.stagingDave)
        ].map { id, token in
            let name = id.capitalized
            return UserCredentials(
                id: id,
                name: name,
                avatarURL: URL(string: "https://getstream.io/random_png?id=\(id)&name=\(name)&size=200")!,
                token: token,
                birthLand: "Staging"
            )
        }
    }

    static func builtInUsersByID(id: String) -> UserCredentials? {
        builtInUsers.first { $0.id == id }
    }

    static var luke: Self {
        .init(
            id: "luke_skywalker",
            name: "Luke Skywalker",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/2/20/LukeTLJ.jpg")!,
            token: DemoUserTokens.luke,
            birthLand: "Tatooine"
        )
    }

    static var leia: Self {
        .init(
            id: "leia_organa",
            name: "Leia Organa",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/f/fc/Leia_Organa_TLJ.png")!,
            token: DemoUserTokens.leia,
            birthLand: "Polis Massa"
        )
    }

    static var hanSolo: Self {
        .init(
            id: "han_solo",
            name: "Han Solo",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/e/e2/TFAHanSolo.png")!,
            token: DemoUserTokens.hanSolo,
            birthLand: "Corellia"
        )
    }

    static var lando: Self {
        .init(
            id: "lando_calrissian",
            name: "Lando Calrissian",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/8/8f/Lando_ROTJ.png")!,
            token: DemoUserTokens.lando,
            birthLand: "Socorro"
        )
    }

    static var chewbacca: Self {
        .init(
            id: "chewbacca",
            name: "Chewbacca",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/4/48/Chewbacca_TLJ.png")!,
            token: DemoUserTokens.chewbacca,
            birthLand: "Kashyyyk"
        )
    }

    static var c3po: Self {
        .init(
            id: "c-3po",
            name: "C-3PO",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/3/3f/C-3PO_TLJ_Card_Trader_Award_Card.png")!,
            token: DemoUserTokens.c3po,
            birthLand: "Affa"
        )
    }

    static var r2d2: Self {
        .init(
            id: "r2-d2",
            name: "R2-D2",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/e/eb/ArtooTFA2-Fathead.png")!,
            token: DemoUserTokens.r2d2,
            birthLand: "Naboo"
        )
    }

    static var anakin: Self {
        .init(
            id: "anakin_skywalker",
            name: "Anakin Skywalker",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/6/6f/Anakin_Skywalker_RotS.png")!,
            token: DemoUserTokens.anakin,
            birthLand: "Tatooine"
        )
    }

    static var obiwan: Self {
        .init(
            id: "obi-wan_kenobi",
            name: "Obi-Wan Kenobi",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/4/4e/ObiWanHS-SWE.jpg")!,
            token: DemoUserTokens.obiwan,
            birthLand: "Stewjon"
        )
    }

    static var padme: Self {
        .init(
            id: "padme_amidala",
            name: "Padmé Amidala",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/b/b2/Padmegreenscrshot.jpg")!,
            token: DemoUserTokens.padme,
            birthLand: "Naboo"
        )
    }

    static var quiGonJinn: Self {
        .init(
            id: "qui-gon_jinn",
            name: "Qui-Gon Jinn",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/f/f6/Qui-Gon_Jinn_Headshot_TPM.jpg")!,
            token: DemoUserTokens.quiGonJinn,
            birthLand: "Coruscant"
        )
    }

    static var maceWindu: Self {
        .init(
            id: "mace_windu",
            name: "Mace Windu",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/5/58/Mace_ROTS.png")!,
            token: DemoUserTokens.maceWindu,
            birthLand: "Haruun Kal"
        )
    }

    static var jarJarBinks: Self {
        .init(
            id: "jar_jar_binks",
            name: "Jar Jar Binks",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/d/d2/Jar_Jar_aotc.jpg")!,
            token: DemoUserTokens.jarJarBinks,
            birthLand: "Naboo"
        )
    }

    static var darthMaul: Self {
        .init(
            id: "darth_maul",
            name: "Darth Maul",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/5/50/Darth_Maul_profile.png")!,
            token: DemoUserTokens.darthMaul,
            birthLand: "Dathomir"
        )
    }

    static var countDooku: Self {
        .init(
            id: "count_dooku",
            name: "Count Dooku",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/b/b8/Dooku_Headshot.jpg")!,
            token: DemoUserTokens.countDooku,
            birthLand: "Serenno"
        )
    }

    static var generalGrievous: Self {
        .init(
            id: "general_grievous",
            name: "General Grievous",
            avatarURL: URL(string: "https://vignette.wikia.nocookie.net/starwars/images/d/de/Grievoushead.jpg")!,
            token: DemoUserTokens.generalGrievous,
            birthLand: "Qymaen jai Sheelal"
        )
    }
}

// MARK: - Tokens for different Api Keys

struct DemoApiKeys: RawRepresentable, Equatable, Hashable {
    var rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    static let frankfurtC1: DemoApiKeys = .init(rawValue: "8br4watad788") // UIKit default
    static let frankfurtC2: DemoApiKeys = .init(rawValue: "pd67s34fzpgw") // Frankfurt C2 Staging
    static let usEastC6: DemoApiKeys = .init(rawValue: "zcgvnykxsfm8") // SwiftUI default
    static let usEastStaging: DemoApiKeys = .init(rawValue: "vfa6gxospjf0") // US East staging, app 1731829

    var appName: String? {
        switch self {
        case .frankfurtC1: return "UIKit"
        case .frankfurtC2: return "Frankfurt C2 Staging"
        case .usEastC6: return "SwiftUI"
        case .usEastStaging: return "US East Staging"
        default: return nil
        }
    }

    var customBaseURL: URL? {
        switch self {
        case .frankfurtC1: return nil
        case .frankfurtC2: return URL(string: "https://chat-edge-frankfurt-ce1.stream-io-api.com/")
        case .usEastC6: return nil
        case .usEastStaging: return URL(string: "https://chat-edge-us-east1-ce1.gcp.stream-io-api.com/")
        default: return nil
        }
    }

    static func ~= (pattern: DemoApiKeys, value: DemoApiKeys) -> Bool {
        value.rawValue == pattern.rawValue
    }

    static func ~= (pattern: String, value: DemoApiKeys) -> Bool {
        value.rawValue == pattern
    }

    static func ~= (pattern: DemoApiKeys, value: String) -> Bool {
        value == pattern.rawValue
    }
}

enum DemoUserTokens {
    // US East staging app (1731829)
    static let stagingAlice: Token = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjogImFsaWNlIn0.V2Yxh71BEqEAvhmTiCMNjCzgKQ1F1AixFgZuGuv8vqw"
    static let stagingBob: Token = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjogImJvYiJ9.0fUnI4398M0CxzmbyIrJ3xRG4H2vMQCXcS_1xu7bsOk"
    static let stagingCarol: Token = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjogImNhcm9sIn0._Oe0Ne3nFJ0u_U-xQGhFZ42MwZT2oZl-Cmk08VALE7I"
    static let stagingDave: Token = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjogImRhdmUifQ.2eboGhGJVE03meTKfNVOgKsPTZ_QRIB5u-r9cjBQ40E"

    static var luke: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzYsInVzZXJfaWQiOiJsdWtlX3NreXdhbGtlciJ9.Xyv0_1WBXMeORGGsB_wdSMfPgZ-4GNOYsu97bxLGwSY"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoibHVrZV9za3l3YWxrZXIifQ.hZ59SWtp_zLKVV9ShkqkTsCGi_jdPHly7XNCf5T_Ev0"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoibHVrZV9za3l3YWxrZXIifQ.b6EiC8dq2AHk0JPfI-6PN-AM9TVzt8JV-qB1N9kchlI"
        default:
            ""
        }
    }
    
    static var leia: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzYsInVzZXJfaWQiOiJsZWlhX29yZ2FuYSJ9.cWfOFnZqsy2pdUgvkQzIOStLCkbBMPtBOnSp9YeyzSg"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoibGVpYV9vcmdhbmEifQ.8NXs4DZrx_hljsaC8d6xlZ07FUgenKmb6hDNU-KFQ3M"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoibGVpYV9vcmdhbmEifQ.Z5jwZggIKuspn1Z76MJHF9AY_VdAFg_jnTS6CP5ZZN0"
        default:
            ""
        }
    }
    
    static var hanSolo: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzYsInVzZXJfaWQiOiJoYW5fc29sbyJ9.3h98H6bqkJrRHMaLclOz751Do-aW6NjitXEf0UwjUhY"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiaGFuX3NvbG8ifQ.lLYA_RUGZlmWULg-En-7tbTAuoVWFSR1-ad_e7s8PqM"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiaGFuX3NvbG8ifQ.b5lfc4dHWbfxKFF_NdEGd9K25U6ywSp5ImBW_ncO3OA"
        default:
            ""
        }
    }
    
    static var lando: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzYsInVzZXJfaWQiOiJsYW5kb19jYWxyaXNzaWFuIn0.Ggr49rd-FNRBzZBMxrrPm4vrwuYGyB5IfIPJZ74OSW4"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoibGFuZG9fY2Fscmlzc2lhbiJ9.QIxUC5nTo3x1C4bkyEv5b8-pHZwIE5BDeRuBw4Z1K14"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoibGFuZG9fY2Fscmlzc2lhbiJ9.jtR-LRHNSLhPJLlrNOMWa4VF5ublU-vySD9efv-8o8g"
        default:
            ""
        }
    }
    
    static var chewbacca: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzUsInVzZXJfaWQiOiJjaGV3YmFjY2EifQ.JuF_LXZ2-s9ZJGWisXFUD8v2vbDRGdnC-XdLebF-a8c"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiY2hld2JhY2NhIn0.4FJLy1za8OWCS8Bf6fW76w_TGfvJ0Q8o60gLk0qtrnc"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiY2hld2JhY2NhIn0.GVzFcua20gVefzmEMlEX-dJXX56Dyoza3Vfkqin1yTc"
        default:
            ""
        }
    }
    
    static var c3po: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzUsInVzZXJfaWQiOiJjLTNwbyJ9.8skqpsVhsEFL9n8Vy__7VmHSeFgo0jVZq2kU6NCIOWY"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiYy0zcG8ifQ.CHaRSL3UfqDjUbp-W3VCxcTbD40YzdNKt_X7of9e5hY"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiYy0zcG8ifQ._3IfTtUJTexVfCOt9mL22mLeAogaOXPR-5d3kq_h8cs"
        default:
            ""
        }
    }
    
    static var r2d2: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzcsInVzZXJfaWQiOiJyMi1kMiJ9.3hU0nihV1FNln53yuY6lGAnDEONGvObIUdN4tFhqaiI"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoicjItZDIifQ.eew9OeGYjpyYY44s0R5PyMAy5mwlyUYnKJRDPccV2hM"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoicjItZDIifQ.zoi2pzALI8a2sQFLhOIxnZawHooj_PqJF0jToqOpNP4"
        default:
            ""
        }
    }
    
    static var anakin: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzUsInVzZXJfaWQiOiJhbmFraW5fc2t5d2Fsa2VyIn0.xG6PQN83zXkCZjG8jgDhhumxXqOvYcdTOTGSKCq30jA"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiYW5ha2luX3NreXdhbGtlciJ9.4Rsce_GZeY9g4SHAVgqkjgqAHl70_8iSHCAYeRSuMY8"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiYW5ha2luX3NreXdhbGtlciJ9.ZwCV1qPrSAsie7-0n61JQrSEDbp6fcMgVh4V2CB0kM8"
        default:
            ""
        }
    }
    
    static var obiwan: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzYsInVzZXJfaWQiOiJvYmktd2FuX2tlbm9iaSJ9.ocf8Ynxukod8UzCBC_-HI2AzfJquVef3n897S4DLZlA"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoib2JpLXdhbl9rZW5vYmkifQ.837rrq4z5caoA_xIiTVo7lRGj0hK3NxpBZ-gXPLkjvY"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoib2JpLXdhbl9rZW5vYmkifQ.PU1vMfuhVi7gpfk3TBwM9KmtVldEtsFER8OElLfzFig"
        default:
            ""
        }
    }
    
    static var padme: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzYsInVzZXJfaWQiOiJwYWRtZV9hbWlkYWxhIn0.h3fhs3rW8tocvUn33CuceQthPdI3PYuf06OlrDyW0F8"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoicGFkbWVfYW1pZGFsYSJ9.4czOc0NE73usN7eSUoWzg6-_sw5BhahE_QRMC-minHc"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoicGFkbWVfYW1pZGFsYSJ9.qT6nK_5eys8GRK-G_rCD-u58UBq245umMTmE2nVtgm0"
        default:
            ""
        }
    }
    
    static var quiGonJinn: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzcsInVzZXJfaWQiOiJxdWktZ29uX2ppbm4ifQ.-bSgY8Q8j8DoKdWAI8d3EouPt4vc8iYyENwzXOB8sQ0"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoicXVpLWdvbl9qaW5uIn0.P4Dwkdze9u_fcz8LtDb8ngroYVDKjT0eZoRoIsDB0oA"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoicXVpLWdvbl9qaW5uIn0.HvKHNYXUdlay07mUZvsSFdQYi_3SXPr_kxYaaiEr278"
        default:
            ""
        }
    }
    
    static var maceWindu: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzYsInVzZXJfaWQiOiJtYWNlX3dpbmR1In0.3-HQLBHN2qko_wDaj1WnGY0OiIR9PCXyWw6trc4xHHM"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoibWFjZV93aW5kdSJ9.YzF0Nw8A-2lLgce-eVn6FCH1E2qZ_iSHECoaRJwXpPk"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoibWFjZV93aW5kdSJ9.K6dE1tos0X1bKoehbRQ6DedQcMJf5ZOGY_n9aEioU7A"
        default:
            ""
        }
    }
    
    static var jarJarBinks: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzYsInVzZXJfaWQiOiJqYXJfamFyX2JpbmtzIn0.btBovuFSyQ-4pMZ4VtLyTLswrL8v3eM37YO2Lu-7OAk"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiamFyX2phcl9iaW5rcyJ9.0Er20q16yB849nTfxmpuk5WwYc7VQWxVQ11jqIzGakk"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiamFyX2phcl9iaW5rcyJ9.wkaMfsuQPlmK1kSPM4f1CVtcVSkZCUL1EMOyp9DT8ns"
        default:
            ""
        }
    }
    
    static var darthMaul: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzYsInVzZXJfaWQiOiJkYXJ0aF9tYXVsIn0.kh7NwbF3VneOOugww6bQ7w_0LgTJ1HbjA5iJ82WIKq4"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiZGFydGhfbWF1bCJ9.xuUrNRTZEIBYHBAJzi4sJVxSIEEii_GF2AQcLMXzg9o"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiZGFydGhfbWF1bCJ9.eUlDsRbZb5SEd0d8WsjZTzg8SYWOinNf6FiGJHS2Qwg"
        default:
            ""
        }
    }
    
    static var countDooku: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzUsInVzZXJfaWQiOiJjb3VudF9kb29rdSJ9.egyt2Nbp_AEespjSFzu-AnQaBXXyR8chcBLn8EsEkeQ"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiY291bnRfZG9va3UifQ.N3z0edz50FGK7SmCkbNaKBR0DFZdnTwt3mGFrH0WQkQ"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiY291bnRfZG9va3UifQ.2RPv-5vrHTAUGOmZUQFeHZ0hyLj-N-34l4s_9edgEfU"
        default:
            ""
        }
    }
    
    static var generalGrievous: Token {
        switch apiKeyString {
        case DemoApiKeys.frankfurtC1:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpYXQiOjE3OTgyNzkzNzYsInVzZXJfaWQiOiJnZW5lcmFsX2dyaWV2b3VzIn0.aVIvbXpgjRiGVLockJStQUPbEHVWKaE1Ab3w94P3qDc"
        case DemoApiKeys.frankfurtC2:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiZ2VuZXJhbF9ncmlldm91cyJ9.vMoJdWKPt4rsRtcdHiYZxlVkn2jybz5OvpwJnwA5JBk"
        case DemoApiKeys.usEastC6:
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiZ2VuZXJhbF9ncmlldm91cyJ9.g2UUZdENuacFIxhYCylBuDJZUZ2x59MTWaSpndWGCTU"
        default:
            ""
        }
    }
}
