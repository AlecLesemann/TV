.pragma library
// What differs between the services.
//   channel   its web channel on TVmaze          providers   its numbers on TMDB
//   web       the hidden app that shows its site  direct      turns an address from TVmaze into the one that plays, or ""
//   search    its search page, if it takes words in the address
//   known     series to begin with. TVmaze has no list by service, so each is looked up once and dropped if it is not there.
var all = {
    netflix: {
        id: "netflix", web: "netflix-web", name: "Netflix", channel: 1, providers: "8", tint: "#7a1c22", home: "https://www.netflix.com/browse", films: "https://www.netflix.com/browse/genre/34399",
        needs: "a Netflix subscription",
        direct: u => { const m = /netflix\.com\/(?:[a-z-]+\/)?(?:title|watch)\/(\d+)/.exec(u); return m ? "https://www.netflix.com/watch/" + m[1] : "" },
        search: q => "https://www.netflix.com/search?q=" + encodeURIComponent(q),
        known: ["Stranger Things", "Wednesday", "Squid Game", "The Crown", "Bridgerton", "The Witcher", "Ozark", "Black Mirror", "Money Heist", "Narcos", "Dark", "Lupin", "One Piece", "3 Body Problem", "The Diplomat", "The Night Agent", "Arcane", "BoJack Horseman", "Love, Death & Robots", "Sex Education", "The Umbrella Academy", "Mindhunter", "Queer Eye", "Formula 1: Drive to Survive", "Chef's Table", "Our Planet", "Avatar: The Last Airbender", "Emily in Paris", "Beef", "Ripley", "Adolescence", "House of Cards", "Orange Is the New Black", "The Queen's Gambit", "Russian Doll", "Heartstopper"]
    },
    primevideo: {
        id: "primevideo", web: "primevideo-web", name: "Prime Video", channel: 3, providers: "9|119", tint: "#0d5f9e", home: "https://www.primevideo.com/", films: "https://www.primevideo.com/movie",
        needs: "Amazon Prime or Prime Video",
        direct: u => /^https:\/\/(www\.)?primevideo\.com\/.*(detail|dp)\//.test(u) ? u : "",
        search: q => "https://www.primevideo.com/search?phrase=" + encodeURIComponent(q),
        known: ["The Boys", "Reacher", "Fallout", "The Lord of the Rings: The Rings of Power", "Tom Clancy's Jack Ryan", "The Marvelous Mrs. Maisel", "Good Omens", "Invincible", "The Man in the High Castle", "Upload", "Bosch", "Bosch: Legacy", "Gen V", "The Wheel of Time", "Mr. & Mrs. Smith", "Clarkson's Farm", "The Grand Tour", "Hunters", "Carnival Row", "Undone", "The Legend of Vox Machina", "Fleabag", "Cross", "Citadel", "The Summer I Turned Pretty", "The Terminal List", "Outer Range", "Homecoming", "Tales from the Loop", "The Devil's Hour", "Sneaky Pete", "Goliath", "LOL: Last One Laughing Canada", "Hazbin Hotel"]
    },
    appletv: {
        id: "appletv", web: "appletv-web", name: "Apple TV", channel: 310, providers: "350", tint: "#4a4e59", home: "https://tv.apple.com/", films: "",
        needs: "an Apple TV subscription",
        direct: u => /^https:\/\/tv\.apple\.com\/.*umc\.cmc\./.test(u) ? u : "",
        search: q => "https://tv.apple.com/search?term=" + encodeURIComponent(q),
        known: ["Ted Lasso", "Severance", "Silo", "Slow Horses", "Foundation", "For All Mankind", "The Morning Show", "Shrinking", "Pachinko", "Bad Sisters", "See", "Servant", "Black Bird", "Hijack", "Mythic Quest", "Invasion", "Dark Matter", "Monarch: Legacy of Monsters", "Presumed Innocent", "Masters of the Air", "Lessons in Chemistry", "Sugar", "Defending Jacob", "Tehran", "Trying", "Central Park", "Schmigadoon!", "Prehistoric Planet", "The Studio", "Your Friends & Neighbors", "Pluribus", "Murderbot", "Long Way Up", "Acapulco", "Dickinson", "Disclaimer"]
    },
    disneyplus: {
        id: "disneyplus", web: "disneyplus-web", name: "Disney+", channel: 287, providers: "337", tint: "#16408f", home: "https://www.disneyplus.com/", films: "https://www.disneyplus.com/browse/movies",
        needs: "a Disney+ subscription",
        direct: u => /^https:\/\/(www\.)?disneyplus\.com\/.*(series|movies|browse|play)\//.test(u) ? u : "",
        search: null,
        known: ["The Mandalorian", "Loki", "Andor", "WandaVision", "Ahsoka", "Obi-Wan Kenobi", "The Falcon and The Winter Soldier", "Hawkeye", "Moon Knight", "Ms. Marvel", "She-Hulk: Attorney at Law", "What If...?", "Star Wars: The Bad Batch", "Star Wars: Visions", "The Book of Boba Fett", "Percy Jackson and the Olympians", "X-Men '97", "Agatha All Along", "Star Wars: Skeleton Crew", "Daredevil: Born Again", "Secret Invasion", "The World According to Jeff Goldblum", "High School Musical: The Musical: The Series", "Gravity Falls", "Monsters at Work", "The Mysterious Benedict Society", "Limitless with Chris Hemsworth", "The Acolyte", "Welcome to Earth", "Willow", "Renegade Nell", "Ironheart", "Echo", "Goosebumps", "The Beatles: Get Back"]
    }
}
// The film genres of TMDB that get a row.
var filmGenres = [[28, "Action"], [35, "Comedy"], [18, "Drama"], [53, "Thrillers"], [878, "Science fiction"], [16, "Animation"], [10751, "Family"], [99, "Documentaries"]]
