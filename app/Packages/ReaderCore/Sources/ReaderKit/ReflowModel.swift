import Foundation

/// Una línea de texto de la página, en coordenadas de página (puntos, origen abajo-izquierda; `y` es el borde inferior).
public struct ReflowLine: Equatable, Sendable {
    public var text: String
    public var x: Double, y: Double, width: Double, height: Double

    public init(text: String, x: Double, y: Double, width: Double, height: Double) {
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Bloque del texto reajustable.
public enum ReflowBlock: Equatable, Sendable {
    case heading(String)
    case paragraph(String)
    /// Región de la página que se muestra como recorte (ecuación o figura), en coordenadas de página.
    case crop(x: Double, y: Double, width: Double, height: Double)
}

public enum ReflowBuilder {
    /// Regex compilados una vez: etiqueta de ecuación al final de la línea, y encabezado numerado.
    private static let equationTag = try! Regex(#"\(\d+(?:\.\d+)*[a-z]?\)$"#)
    private static let numberedHeading = try! Regex(#"^\d+(?:\.\d+)*\.?\s+\p{Lu}"#)

    /// Guiones suaves según la fuente: U+00AD, y U+0002 / U+FFFE (marcadores que algunas fuentes dejan en la capa de texto).
    public static let softHyphens: Set<Character> = ["\u{00AD}", "\u{0002}", "\u{FFFE}"]

    /// Guiones suaves que quedan dentro de una cadena (no a final de línea): entre dos letras no se ven (se quitan);
    /// en cualquier otro sitio se muestran como "-".
    public static func cleanSoftHyphens(_ s: String) -> String {
        guard s.contains(where: softHyphens.contains) else { return s }
        let chars = Array(s)
        var out = ""
        for (i, c) in chars.enumerated() {
            guard softHyphens.contains(c) else { out.append(c); continue }
            let before = i > 0 && chars[i - 1].isLetter
            let after = i + 1 < chars.count && chars[i + 1].isLetter
            if !(before && after) { out.append("-") }
        }
        return out
    }

    /// Une líneas de un párrafo: si una línea acaba en un guion suave (U+00AD, U+0002, U+FFFE) se quita y la palabra
    /// continúa en la siguiente sin espacio; si acaba en "-" y la siguiente empieza en minúscula, igual; si no, une
    /// con un espacio. Colapsa espacios repetidos y recorta extremos.
    public static func joinLines(_ texts: [String]) -> String {
        var result = ""
        var glue = false                       // la línea anterior acabó en guion suave: la siguiente se pega
        for raw in texts {
            var piece = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if piece.isEmpty { continue }
            let soft = piece.last.map(softHyphens.contains) ?? false
            if soft { piece.removeLast() }
            piece = cleanSoftHyphens(piece)
            if result.isEmpty {
                result = piece
            } else if glue {
                result += piece
            } else if result.hasSuffix("-"), let first = piece.first, first.isLowercase {
                // Guion de fin de línea: se quita y la palabra continúa sin espacio
                result.removeLast()
                result += piece
            } else {
                result += " " + piece
            }
            glue = soft
        }
        return result.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Mediana de las alturas de línea (0 si no hay líneas).
    public static func bodyHeight(_ lines: [ReflowLine]) -> Double {
        let heights = lines.map(\.height).sorted()
        guard !heights.isEmpty else { return 0 }
        let mid = heights.count / 2
        if heights.count % 2 == 1 { return heights[mid] }
        return (heights[mid - 1] + heights[mid]) / 2
    }

    /// ¿La línea es matemática en display (ecuación suelta) y no prosa?
    public static func isDisplayMath(_ line: ReflowLine, columnMinX: Double, columnMaxX: Double) -> Bool {
        let t = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = t.split(whereSeparator: { $0.isWhitespace })
        let alphabetic = words.filter(isAlphabeticWord).count
        // (a) Etiqueta de ecuación al final, con casi nada de prosa
        if t.contains(equationTag), alphabetic <= 3 { return true }
        // (b) Sangrada a ambos lados y sin ser claramente prosa. No se exige ver símbolos como "=": muchas fuentes
        // matemáticas los codifican como otras letras en la capa de texto. Ante la duda se prefiere recorte: un
        // recorte de más se ve igual que en la página; una ecuación tratada como texto sale ilegible.
        let w = columnMaxX - columnMinX
        let indentedLeft = line.x >= columnMinX + 0.08 * w
        let indentedRight = line.x + line.width <= columnMaxX - 0.08 * w
        let clearlyProse = alphabetic >= 4 && alphabetic * 5 >= words.count * 4
        return indentedLeft && indentedRight && !clearlyProse
    }

    /// ¿La línea es un encabezado?
    public static func isHeading(_ line: ReflowLine, bodyHeight: Double) -> Bool {
        let t = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count < 90, !t.hasSuffix("."), !t.hasSuffix(",") else { return false }
        // Un encabezado tiene palabras: restos de símbolos ("ˇˇˇˇ") no lo son
        guard t.split(whereSeparator: { $0.isWhitespace }).contains(where: isAlphabeticWord) else { return false }
        // Con altura de cuerpo 0 (sin datos fiables) la comparación de altura no dice nada
        if bodyHeight > 0, line.height >= 1.15 * bodyHeight { return true }
        return t.count < 70 && t.contains(numberedHeading)
    }

    /// Convierte las líneas de UNA columna (ordenadas de arriba abajo, es decir `y` decreciente) en bloques.
    public static func blocks(lines: [ReflowLine], columnMinX: Double, columnMaxX: Double) -> [ReflowBlock] {
        // Líneas vacías: se ignoran por completo (también para la altura de cuerpo)
        let content = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let h = bodyHeight(content)
        let w = columnMaxX - columnMinX

        var out: [ReflowBlock] = []
        var para: [String] = []          // textos del párrafo abierto
        var math: [ReflowLine] = []      // grupo de ecuaciones abierto
        var mathAbove: Double?           // borde inferior de la línea que precede al grupo
        var current: ReflowLine?         // línea que se está procesando (la que sigue al grupo cuando se cierra)
        var prose: ReflowLine?           // última línea de prosa
        var prev: ReflowLine?            // última línea (de cualquier tipo)

        func closePara() {
            guard !para.isEmpty else { return }
            let s = joinLines(para)
            if !s.isEmpty { out.append(.paragraph(s)) }
            para = []
        }
        func closeMath() {
            guard !math.isEmpty else { return }
            let top = math.map(\.y).min() ?? 0
            let bottom = math.map { $0.y + $0.height }.max() ?? 0
            // Los signos altos (integrales, barras, fracciones) sobresalen de la caja de la línea: margen de 0,6 líneas,
            // pero sin invadir el renglón de texto de arriba ni el de abajo.
            var lo = top - 0.6 * h, hi = bottom + 0.6 * h
            if let a = mathAbove { hi = min(hi, max(a, bottom)) }
            if let c = current { lo = max(lo, min(c.y + c.height, top)) }
            out.append(.crop(x: columnMinX, y: lo, width: w, height: hi - lo))
            math = []
        }
        /// Hueco vertical entre la línea anterior y esta (negativo si se solapan)
        func gap(before line: ReflowLine) -> Double? {
            guard let p = prev else { return nil }
            return p.y - (line.y + line.height)
        }

        // Fragmentos pegados a una ecuación (exponentes, índices, trozos de fórmula en su propia "línea"): pasan a
        // formar parte de ella. Fragmento = como mucho una palabra alfabética y menos del 60 % del ancho.
        var isMath = content.map { isDisplayMath($0, columnMinX: columnMinX, columnMaxX: columnMaxX) }
        func fragment(_ l: ReflowLine) -> Bool {
            l.width < 0.6 * w && l.text.split(whereSeparator: { $0.isWhitespace }).filter(isAlphabeticWord).count <= 1
        }
        func near(_ a: ReflowLine, _ b: ReflowLine) -> Bool {       // a encima de b, casi sin hueco
            a.y - (b.y + b.height) < 1.5 * h
        }
        var changed = true
        while changed {
            changed = false
            for i in content.indices where !isMath[i] && fragment(content[i]) {
                let up = i > 0 && isMath[i - 1] && near(content[i - 1], content[i])
                let down = i + 1 < content.count && isMath[i + 1] && near(content[i], content[i + 1])
                if up || down { isMath[i] = true; changed = true }
            }
        }

        for (i, line) in content.enumerated() {
            current = line
            // 1. Hueco grande: posible figura entre dos bloques de texto
            if let g = gap(before: line), g > 3 * h {
                closePara()
                closeMath()
                out.append(.crop(x: columnMinX, y: line.y + line.height, width: w, height: g))
            }

            if isMath[i] {
                // 2. Ecuación suelta: se acumula en el grupo de ecuaciones
                closePara()
                if math.isEmpty { mathAbove = prev?.y }
                math.append(line)
            } else if isHeading(line, bodyHeight: h) {
                // 3. Encabezado
                closePara()
                closeMath()
                out.append(.heading(cleanSoftHyphens(line.text.trimmingCharacters(in: .whitespacesAndNewlines))))
                prose = nil
            } else {
                // 4. Prosa: nuevo párrafo si hay hueco grande o sangría respecto a la línea de prosa anterior
                closeMath()
                let g = gap(before: line) ?? 0
                let indented = prose.map { line.x - $0.x > 0.8 * h } ?? false
                if !para.isEmpty, g > 0.7 * h || indented {
                    closePara()
                }
                para.append(line.text.trimmingCharacters(in: .whitespacesAndNewlines))
                prose = line
            }
            prev = line
        }

        // 5. Al final se cierra lo que quede abierto
        current = nil
        closeMath()
        closePara()
        return out
    }

    /// Palabra alfabética: al menos 3 letras, sin contar la puntuación `.,;:()`.
    private static func isAlphabeticWord(_ token: Substring) -> Bool {
        let stripped = token.filter { !".,;:()".contains($0) }
        return stripped.count >= 3 && stripped.allSatisfy { $0.isLetter }
    }
}
