import Foundation

/// Very common two- and three-letter words. Short words are too ambiguous for the
/// dictionary alone ("vs", "kb"), so only these are fixed automatically, and only
/// at the start of a phrase.
public enum ShortWords {
    private static let russian: Set<String> = Set("""
    не на что он как то все всё она так его но да ты же вы за бы по её мне вот от нет из ему уже или ни мы до \
    вас нас это их чем мой моя мои кто там тут где при для был раз дом год два три наш ваш без под над про они \
    оно эти тот ну ой ага вам нам им ей эта эту тем том вся всю сам жду иду дай дам дал ок как так кому куда \
    там мне тебе себя твой свой
    """.split(separator: " ").map(String.init).filter { $0.count <= 3 })

    private static let english: Set<String> = Set("""
    the and for are but not you all can had her was one our out day get has him his how new now old see two way \
    who did its let put say she too use is in it to on at as be by he we do if my up so no me am an or go ok hi \
    yes hey why any may yet off few own run got lot big buy try ask bad
    """.split(separator: " ").map(String.init))

    public static func contains(_ word: String, language: ScriptLanguage) -> Bool {
        (language == .english ? english : russian).contains(word)
    }
}
