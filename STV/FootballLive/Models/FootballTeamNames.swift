import Foundation

/// 英文名 → 中文名映射。
/// 数据来源：
/// - `football_names_zh.json`：参考 github.com/ddzyx/football-team-names-zh（MIT，球小策）导出的
///   球队/赛事中文名与别名，随包分发，许可证见 Resources/Licenses/football-team-names-zh-LICENSE.txt；
/// - 下方内置表：补充常见国家队、短名/别名与联赛标识。
/// 命中时界面用中文做主标题，英文原名以小字显示在下方；未命中时维持原有英文展示。
enum FootballTeamNameMap {
    /// 归一化名称：忽略大小写、重音、全半角与空格/标点差异。
    static func normalize(_ raw: String) -> String {
        let folded = raw.folding(
            options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US")
        )
        return String(folded.filter { $0.isLetter || $0.isNumber }).lowercased()
    }

    static func chineseName(for name: String, shortName: String?) -> String? {
        for candidate in [shortName, Optional(name)] {
            guard let candidate, !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if let value = lookup[normalize(candidate)] { return value }
        }
        return nil
    }

    /// 联赛名翻译：先按完整名称匹配，再剥离 ESPN 常带的国别前缀后重试。
    static func chineseLeagueName(for raw: String) -> String? {
        if let value = resource.leagues[normalize(raw)] { return value }
        let parts = raw.split(separator: " ", maxSplits: 1).map(String.init)
        if parts.count == 2, leaguePrefixes.contains(parts[0].lowercased()) {
            if let value = resource.leagues[normalize(parts[1])] { return value }
        }
        return nil
    }

    /// ESPN 联赛名常见的国别/地区形容词前缀。
    private static let leaguePrefixes: Set<String> = [
        "english", "spanish", "german", "italian", "french", "dutch", "portuguese", "belgian",
        "turkish", "scottish", "welsh", "irish", "northern", "brazilian", "argentine", "argentinian",
        "american", "mexican", "japanese", "korean", "chinese", "australian", "saudi", "danish",
        "norwegian", "swedish", "finnish", "icelandic", "greek", "swiss", "austrian", "czech",
        "polish", "russian", "ukrainian", "romanian", "hungarian", "croatian", "serbian", "bulgarian",
        "slovak", "slovenian", "bosnian", "albanian", "israeli", "cypriot", "egyptian", "moroccan",
        "tunisian", "algerian", "nigerian", "ghanaian", "cameroonian", "ivorian", "indian", "thai",
        "vietnamese", "indonesian", "malaysian", "singaporean", "emirati", "qatari", "iranian",
        "iraqi", "jordanian", "uzbek", "kazakh", "belarusian", "canadian", "costa", "honduran",
        "panamanian", "paraguayan", "uruguayan", "colombian", "chilean", "peruvian", "ecuadorian",
        "bolivian", "venezuelan", "kenyan", "senegalese", "south"
    ]

    private static let resource = FootballNameResource.payload

    private static let lookup: [String: String] = {
        var map = resource.teams
        for (key, value) in raw {
            let normalized = normalize(key)
            guard !normalized.isEmpty, map[normalized] == nil else { continue }
            map[normalized] = value
        }
        return map
    }()

    private static let raw: [String: String] = [
        // 国家队 / 地区队
        "Afghanistan": "阿富汗", "Albania": "阿尔巴尼亚", "Algeria": "阿尔及利亚",
        "Andorra": "安道尔", "Angola": "安哥拉", "Argentina": "阿根廷", "Armenia": "亚美尼亚",
        "Australia": "澳大利亚", "Austria": "奥地利", "Azerbaijan": "阿塞拜疆",
        "Bahrain": "巴林", "Bangladesh": "孟加拉国", "Belarus": "白俄罗斯", "Belgium": "比利时",
        "Bolivia": "玻利维亚", "Bosnia and Herzegovina": "波黑", "Botswana": "博茨瓦纳",
        "Brazil": "巴西", "Bulgaria": "保加利亚", "Burkina Faso": "布基纳法索",
        "Cameroon": "喀麦隆", "Canada": "加拿大", "Cape Verde": "佛得角",
        "Chile": "智利", "China": "中国", "China PR": "中国", "Colombia": "哥伦比亚",
        "Congo": "刚果", "Costa Rica": "哥斯达黎加", "Croatia": "克罗地亚",
        "Cuba": "古巴", "Curacao": "库拉索", "Cyprus": "塞浦路斯",
        "Czech Republic": "捷克", "Czechia": "捷克", "Denmark": "丹麦",
        "Dominican Rep": "多米尼加", "Dominican Republic": "多米尼加",
        "Ecuador": "厄瓜多尔", "Egypt": "埃及", "El Salvador": "萨尔瓦多",
        "England": "英格兰", "Estonia": "爱沙尼亚", "Ethiopia": "埃塞俄比亚",
        "Faroe Islands": "法罗群岛", "Fiji": "斐济", "Finland": "芬兰",
        "France": "法国", "Gabon": "加蓬", "Georgia": "格鲁吉亚", "Germany": "德国",
        "Ghana": "加纳", "Gibraltar": "直布罗陀", "Greece": "希腊",
        "Guatemala": "危地马拉", "Guinea": "几内亚", "Haiti": "海地",
        "Honduras": "洪都拉斯", "Hong Kong": "中国香港", "Hungary": "匈牙利",
        "Iceland": "冰岛", "India": "印度", "Indonesia": "印度尼西亚",
        "Iran": "伊朗", "Iraq": "伊拉克", "Ireland": "爱尔兰",
        "Republic of Ireland": "爱尔兰", "Israel": "以色列", "Italy": "意大利",
        "Ivory Coast": "科特迪瓦", "Cote d'Ivoire": "科特迪瓦", "Jamaica": "牙买加",
        "Japan": "日本", "Jordan": "约旦", "Kazakhstan": "哈萨克斯坦",
        "Kenya": "肯尼亚", "Korea Republic": "韩国", "South Korea": "韩国",
        "Kuwait": "科威特", "Kyrgyzstan": "吉尔吉斯斯坦", "Latvia": "拉脱维亚",
        "Lebanon": "黎巴嫩", "Libya": "利比亚", "Lithuania": "立陶宛",
        "Luxembourg": "卢森堡", "Malaysia": "马来西亚", "Mali": "马里",
        "Malta": "马耳他", "Mauritania": "毛里塔尼亚", "Mauritius": "毛里求斯",
        "Mexico": "墨西哥", "Moldova": "摩尔多瓦", "Montenegro": "黑山",
        "Morocco": "摩洛哥", "Mozambique": "莫桑比克", "Namibia": "纳米比亚",
        "Netherlands": "荷兰", "New Caledonia": "新喀里多尼亚",
        "New Zealand": "新西兰", "Niger": "尼日尔", "Nigeria": "尼日利亚",
        "North Macedonia": "北马其顿", "Northern Ireland": "北爱尔兰",
        "Norway": "挪威", "Oman": "阿曼", "Pakistan": "巴基斯坦",
        "Palestine": "巴勒斯坦", "Panama": "巴拿马", "Paraguay": "巴拉圭",
        "Peru": "秘鲁", "Philippines": "菲律宾", "Poland": "波兰",
        "Portugal": "葡萄牙", "Qatar": "卡塔尔", "Romania": "罗马尼亚",
        "Russia": "俄罗斯", "Rwanda": "卢旺达", "Saudi Arabia": "沙特阿拉伯",
        "Scotland": "苏格兰", "Senegal": "塞内加尔", "Serbia": "塞尔维亚",
        "Sierra Leone": "塞拉利昂", "Singapore": "新加坡", "Slovakia": "斯洛伐克",
        "Slovenia": "斯洛文尼亚", "Solomon Islands": "所罗门群岛",
        "South Africa": "南非", "Spain": "西班牙", "Sudan": "苏丹",
        "Suriname": "苏里南", "Sweden": "瑞典", "Switzerland": "瑞士",
        "Syria": "叙利亚", "Tahiti": "塔希提", "Tajikistan": "塔吉克斯坦",
        "Tanzania": "坦桑尼亚", "Thailand": "泰国", "Togo": "多哥",
        "Trinidad and Tobago": "特立尼达和多巴哥", "Tunisia": "突尼斯",
        "Turkey": "土耳其", "Turkiye": "土耳其", "Turkmenistan": "土库曼斯坦",
        "Uganda": "乌干达", "Ukraine": "乌克兰", "United Arab Emirates": "阿联酋",
        "UAE": "阿联酋", "United States": "美国", "USA": "美国",
        "Uruguay": "乌拉圭", "Uzbekistan": "乌兹别克斯坦", "Vanuatu": "瓦努阿图",
        "Venezuela": "委内瑞拉", "Vietnam": "越南", "Wales": "威尔士",
        "Yemen": "也门", "Zambia": "赞比亚", "Zimbabwe": "津巴布韦",

        // 英超
        "Arsenal": "阿森纳", "Aston Villa": "阿斯顿维拉", "Bournemouth": "伯恩茅斯",
        "Brentford": "布伦特福德", "Brighton": "布莱顿", "Brighton and Hove Albion": "布莱顿",
        "Chelsea": "切尔西", "Crystal Palace": "水晶宫", "Everton": "埃弗顿",
        "Fulham": "富勒姆", "Ipswich Town": "伊普斯维奇", "Ipswich": "伊普斯维奇",
        "Leeds United": "利兹联", "Leeds": "利兹联", "Leicester City": "莱斯特城",
        "Leicester": "莱斯特城", "Liverpool": "利物浦", "Manchester City": "曼城",
        "Man City": "曼城", "Manchester United": "曼联", "Man United": "曼联",
        "Man Utd": "曼联", "Newcastle United": "纽卡斯尔", "Newcastle": "纽卡斯尔",
        "Nottingham Forest": "诺丁汉森林", "Southampton": "南安普顿",
        "Tottenham Hotspur": "托特纳姆热刺", "Tottenham": "托特纳姆热刺", "Spurs": "托特纳姆热刺",
        "West Ham United": "西汉姆联", "West Ham": "西汉姆联", "Wolverhampton Wanderers": "狼队",
        "Wolves": "狼队", "Coventry City": "考文垂", "Coventry": "考文垂",
        "Sunderland": "桑德兰", "Norwich City": "诺维奇", "Norwich": "诺维奇",
        "Watford": "沃特福德", "Middlesbrough": "米德尔斯堡", "Sheffield United": "谢菲尔德联",
        "Burnley": "伯恩利", "Hull City": "赫尔城", "Swansea City": "斯旺西",
        "Swansea": "斯旺西", "Cardiff City": "卡迪夫城", "Cardiff": "卡迪夫城",
        "Preston North End": "普雷斯顿", "Bristol City": "布里斯托尔城",
        "Millwall": "米尔沃尔", "Portsmouth": "朴茨茅斯", "Derby County": "德比郡",
        "Derby": "德比郡", "Plymouth Argyle": "普利茅斯", "Oxford United": "牛津联",
        "Stoke City": "斯托克城", "Stoke": "斯托克城", "Queens Park Rangers": "女王公园巡游者",
        "QPR": "女王公园巡游者", "West Bromwich Albion": "西布朗", "West Brom": "西布朗",

        // 西甲
        "Alaves": "阿拉维斯", "Athletic Club": "毕尔巴鄂竞技", "Athletic Bilbao": "毕尔巴鄂竞技",
        "Atletico Madrid": "马德里竞技", "Atleti": "马德里竞技", "Barcelona": "巴塞罗那",
        "Barca": "巴塞罗那", "Celta Vigo": "塞尔塔", "Espanyol": "西班牙人",
        "Getafe": "赫塔菲", "Girona": "赫罗纳", "Las Palmas": "拉斯帕尔马斯",
        "Leganes": "莱加内斯", "Mallorca": "马略卡", "Osasuna": "奥萨苏纳",
        "Rayo Vallecano": "巴列卡诺", "Real Betis": "皇家贝蒂斯", "Betis": "皇家贝蒂斯",
        "Real Madrid": "皇家马德里", "Real Sociedad": "皇家社会", "Sevilla": "塞维利亚",
        "Valencia": "瓦伦西亚", "Valladolid": "巴拉多利德", "Villarreal": "比利亚雷亚尔",

        // 德甲
        "Augsburg": "奥格斯堡", "Bayer Leverkusen": "勒沃库森", "Leverkusen": "勒沃库森",
        "Bayern Munich": "拜仁慕尼黑", "Bayern": "拜仁慕尼黑",
        "Bochum": "波鸿", "Borussia Dortmund": "多特蒙德", "Dortmund": "多特蒙德",
        "Borussia Monchengladbach": "门兴格拉德巴赫", "Gladbach": "门兴格拉德巴赫",
        "Eintracht Frankfurt": "法兰克福", "Frankfurt": "法兰克福", "Freiburg": "弗赖堡",
        "Heidenheim": "海登海姆", "Hoffenheim": "霍芬海姆", "Holstein Kiel": "荷尔斯泰因基尔",
        "Kiel": "荷尔斯泰因基尔", "Mainz": "美因茨", "Mainz 05": "美因茨",
        "RB Leipzig": "莱比锡红牛", "Leipzig": "莱比锡红牛", "St Pauli": "圣保利",
        "St. Pauli": "圣保利", "Stuttgart": "斯图加特", "Union Berlin": "柏林联合",
        "Werder Bremen": "云达不莱梅", "Bremen": "云达不莱梅", "Wolfsburg": "沃尔夫斯堡",

        // 意甲
        "Atalanta": "亚特兰大", "Bologna": "博洛尼亚", "Cagliari": "卡利亚里",
        "Como": "科莫", "Empoli": "恩波利", "Fiorentina": "佛罗伦萨", "Genoa": "热那亚",
        "Hellas Verona": "维罗纳", "Verona": "维罗纳", "Inter Milan": "国际米兰",
        "Inter": "国际米兰", "Internazionale": "国际米兰", "Juventus": "尤文图斯",
        "Juve": "尤文图斯", "Lazio": "拉齐奥", "Lecce": "莱切", "AC Milan": "AC米兰",
        "Milan": "AC米兰", "Monza": "蒙扎", "Napoli": "那不勒斯", "Parma": "帕尔马",
        "Roma": "罗马", "Torino": "都灵", "Udinese": "乌迪内斯", "Venezia": "威尼斯",

        // 法甲
        "Angers": "昂热", "Auxerre": "欧塞尔", "Brest": "布雷斯特", "Le Havre": "勒阿弗尔",
        "Lens": "朗斯", "Lille": "里尔", "Lyon": "里昂", "Olympique Lyonnais": "里昂",
        "Marseille": "马赛", "Olympique Marseille": "马赛", "Monaco": "摩纳哥",
        "Montpellier": "蒙彼利埃", "Nantes": "南特", "Nice": "尼斯",
        "Paris Saint-Germain": "巴黎圣日耳曼", "Paris SG": "巴黎圣日耳曼", "PSG": "巴黎圣日耳曼",
        "Reims": "兰斯", "Rennes": "雷恩", "Stade Rennais": "雷恩",
        "Saint-Etienne": "圣埃蒂安", "St Etienne": "圣埃蒂安", "Strasbourg": "斯特拉斯堡",
        "Toulouse": "图卢兹",

        // 欧洲其他常见球队
        "Benfica": "本菲卡", "Porto": "波尔图", "Sporting CP": "葡萄牙体育",
        "Sporting Lisbon": "葡萄牙体育", "Braga": "布拉加", "Ajax": "阿贾克斯",
        "PSV Eindhoven": "埃因霍温", "PSV": "埃因霍温", "Feyenoord": "费耶诺德",
        "AZ Alkmaar": "阿尔克马尔", "Celtic": "凯尔特人", "Rangers": "流浪者",
        "Galatasaray": "加拉塔萨雷", "Fenerbahce": "费内巴切", "Besiktas": "贝西克塔斯",
        "Shakhtar Donetsk": "顿涅茨克矿工", "Dynamo Kyiv": "基辅迪纳摩",
        "Red Star Belgrade": "贝尔格莱德红星", "Partizan": "贝尔格莱德游击队",
        "Dinamo Zagreb": "萨格勒布迪纳摩", "Salzburg": "萨尔茨堡",
        "Sturm Graz": "格拉茨风暴", "Club Brugge": "布鲁日", "Anderlecht": "安德莱赫特",
        "Genk": "亨克", "Union Saint-Gilloise": "圣吉洛斯联", "Olympiacos": "奥林匹亚科斯",
        "Panathinaikos": "帕纳辛奈科斯", "AEK Athens": "AEK雅典", "PAOK": "塞萨洛尼基",
        "Copenhagen": "哥本哈根", "Midtjylland": "中日德兰", "Malmo": "马尔默",
        "Rosenborg": "罗森博格", "Slavia Prague": "布拉格斯拉维亚",
        "Sparta Prague": "布拉格斯巴达", "Viktoria Plzen": "比尔森胜利",
        "Young Boys": "伯尔尼年轻人", "Basel": "巴塞尔", "Zurich": "苏黎世",
        "Ferencvaros": "费伦茨瓦罗斯", "Legia Warsaw": "华沙莱吉亚",
        "Lech Poznan": "波兹南莱赫", "Ludogorets": "卢多戈雷茨",
        "Sheriff Tiraspol": "蒂拉斯波尔警长", "Maccabi Tel Aviv": "特拉维夫马卡比",
        "Qarabag": "卡拉巴赫", "Astana": "阿斯塔纳",

        // 亚洲 / 美洲常见球队
        "Shanghai Port": "上海海港", "Shandong Taishan": "山东泰山",
        "Shanghai Shenhua": "上海申花", "Beijing Guoan": "北京国安",
        "Chengdu Rongcheng": "成都蓉城", "Zhejiang": "浙江队",
        "Tianjin Jinmen Tiger": "天津津门虎", "Wuhan Three Towns": "武汉三镇",
        "Kawasaki Frontale": "川崎前锋", "Yokohama F. Marinos": "横滨水手",
        "Urawa Red Diamonds": "浦和红钻", "Vissel Kobe": "神户胜利船",
        "Ulsan Hyundai": "蔚山现代", "Jeonbuk Hyundai Motors": "全北现代",
        "FC Seoul": "首尔FC", "Al Hilal": "利雅得新月", "Al Nassr": "利雅得胜利",
        "Al Ittihad": "吉达联合", "Al Ahli": "吉达国民",
        "Inter Miami": "迈阿密国际", "LA Galaxy": "洛杉矶银河", "LAFC": "洛杉矶FC",
        "Seattle Sounders": "西雅图海湾人", "Atlanta United": "亚特兰大联",
        "Flamengo": "弗拉门戈", "Palmeiras": "帕尔梅拉斯", "Corinthians": "科林蒂安",
        "Sao Paulo": "圣保罗", "Santos": "桑托斯", "Fluminense": "弗鲁米嫩塞",
        "Botafogo": "博塔弗戈", "Gremio": "格雷米奥", "Internacional": "巴西国际",
        "Boca Juniors": "博卡青年", "River Plate": "河床", "Racing Club": "竞技",
        "Independiente": "独立", "San Lorenzo": "圣洛伦索", "Velez Sarsfield": "萨斯菲尔德"
    ]
}

/// 随包分发的参考数据：归一化英文名 → 中文名。文件缺失时返回空表，界面回退到内置映射。
enum FootballNameResource {
    struct Payload: Decodable {
        var teams: [String: String] = [:]
        var leagues: [String: String] = [:]

        init(teams: [String: String] = [:], leagues: [String: String] = [:]) {
            self.teams = teams
            self.leagues = leagues
        }

        private enum CodingKeys: String, CodingKey { case teams, leagues }

        /// 任一字段缺失或类型异常时只丢弃该字段，避免整张映射表一起失效。
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            teams = (try? container.decode([String: String].self, forKey: .teams)) ?? [:]
            leagues = (try? container.decode([String: String].self, forKey: .leagues)) ?? [:]
        }
    }

    static let payload: Payload = {
        guard let url = Bundle.main.url(forResource: "football_names_zh", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(Payload.self, from: data) else {
            return Payload(teams: [:], leagues: [:])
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

extension FootballLiveTeam {    private var localizedNames: (primary: String, english: String?) {
        if let chinese = FootballTeamNameMap.chineseName(for: name, shortName: shortName) {
            let rawEnglish = (shortName?.isEmpty == false ? shortName : nil) ?? name
            return (chinese, rawEnglish == chinese ? nil : rawEnglish)
        }
        return (shortName ?? name, nil)
    }

    /// 卡片 / 详情页的主标题：命中中文映射时用中文，否则维持英文短名。
    var displayName: String { localizedNames.primary }

    /// 主标题为中文时展示在下方的小字英文原名。
    var displayEnglishName: String? { localizedNames.english }
}
