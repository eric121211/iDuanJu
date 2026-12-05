import Foundation

/// ESPN 联赛名称与技术统计翻译；球队中文名统一由足球直播插件提供。
enum FootballTeamNameMap {
    /// 归一化名称：忽略大小写、重音、全半角与空格/标点差异。
    static func normalize(_ raw: String) -> String {
        let folded = raw.folding(
            options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US")
        )
        return String(folded.filter { $0.isLetter || $0.isNumber }).lowercased()
    }

    /// 联赛名翻译：先按完整名称匹配，再剥离 ESPN 常带的国别前缀后重试。
    static func chineseLeagueName(for raw: String) -> String? {
        if let value = FootballLeagueNameResource.payload.leagues[normalize(raw)] { return value }
        let parts = raw.split(separator: " ", maxSplits: 1).map(String.init)
        if parts.count == 2, leaguePrefixes.contains(parts[0].lowercased()) {
            if let value = FootballLeagueNameResource.payload.leagues[normalize(parts[1])] { return value }
        }
        return nil
    }

    private static let leaguePrefixes: Set<String> = [
        "english", "spanish", "german", "italian", "french", "dutch", "portuguese", "belgian",
        "turkish", "scottish", "welsh", "irish", "northern", "brazilian", "argentine", "argentinian",
        "american", "mexican", "japanese", "korean", "chinese", "australian", "saudi", "danish",
        "norwegian", "swedish", "finnish", "icelandic", "greek", "swiss", "austrian", "czech",
        "polish", "russian", "ukrainian", "romanian", "hungarian", "croatian", "serbian", "bulgarian",
        "slovak", "slovenian", "bosnian", "albanian", "israeli", "cypriot", "egyptian", "moroccan",
        "tunisian", "algerian", "nigerian", "ghanaian", "cameroonian", "ivorian", "indian", "thai",
        "vietnamese", "indonesian", "malaysian", "emirati", "qatari", "iranian", "iraqi", "jordanian",
        "uzbek", "kazakh", "belarusian", "canadian", "costa", "honduran", "panamanian", "paraguayan",
        "uruguayan", "colombian", "chilean", "peruvian", "ecuadorian", "bolivian", "venezuelan",
        "kenyan", "senegalese", "south"
    ]
}

/// 随包分发的联赛中文名称数据，不包含球队映射。
enum FootballLeagueNameResource {
    struct Payload: Decodable {
        var leagues: [String: String] = [:]
    }

    static let payload: Payload = {
        guard let url = Bundle.main.url(forResource: "football_leagues_zh", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(Payload.self, from: data) else {
            return Payload()
        }
        return decoded
    }()
}

/// ESPN 足球技术统计字段名 → 中文名（字段名按大小写、驼峰归一化后匹配）。
enum FootballStatNames {
    static func chinese(_ raw: String) -> String {
        names[FootballTeamNameMap.normalize(raw)] ?? raw
    }

    private static let names: [String: String] = [
        "possessionpct": "控球率", "possessionpercentage": "控球率", "possession": "控球率", "ballpossession": "控球率",
        "foulscommitted": "犯规", "fouls": "犯规",
        "yellowcards": "黄牌", "redcards": "红牌", "yellowredcards": "两黄变红",
        "offsides": "越位", "woncorners": "角球", "corners": "角球",
        "totalshots": "射门", "shots": "射门", "shotsontarget": "射正", "shotsofftarget": "射偏", "shotpct": "射正率",
        "attacks": "进攻", "dangerousattacks": "危险进攻",
        "goals": "进球", "owngoals": "乌龙球", "assists": "助攻",
        "saves": "扑救", "savepct": "扑救成功率",
        "passpct": "传球成功率", "totalpasses": "传球", "accuratepasses": "传球成功",
        "totalcrosses": "传中", "accuratecrosses": "传中成功", "crosspct": "传中成功率",
        "totallongballs": "长传", "accuratelongballs": "长传成功", "longballpct": "长传成功率",
        "totaltackles": "抢断", "effectivetackles": "抢断成功", "tacklespct": "抢断成功率",
        "interceptions": "拦截", "totalclearance": "解围", "effectiveclearance": "解围成功",
        "clearances": "解围", "blockedshots": "封堵射门", "shotsblocked": "被封堵",
        "hitwoodwork": "击中门框", "freekicks": "任意球", "penalties": "点球",
        "penaltygoals": "点球进球", "goalkicks": "门球", "throwins": "界外球",
        "duelswon": "对抗成功", "aerialswon": "争顶成功", "bigchancescreated": "绝佳机会",
        "expectedgoals": "预期进球", "expectedassists": "预期助攻",
        "possessionlost": "丢失球权", "ballrecoveries": "夺回球权",
        "goalkeepersaves": "门将扑救"
    ]
}

extension FootballLiveTeam {
    /// 插件提供并确认中文名时显示中文；否则直接回退到 ESPN 原始英文名。
    var displayName: String {
        let mapped = pluginChineseName?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let mapped, !mapped.isEmpty else { return name }
        return mapped
    }

    /// 只有插件中文名存在时才额外显示 ESPN 英文短名。
    var displayEnglishName: String? {
        guard displayName != name else { return nil }
        let english = (shortName?.isEmpty == false ? shortName : nil) ?? name
        return english == displayName ? nil : english
    }
}
