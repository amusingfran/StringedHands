import Testing
import ReaderKit

@Suite struct ReflowModelTests {
    /// Columna de 400 pt entre x=72 y x=472; líneas de 10 pt de alto por defecto.
    let minX = 72.0, maxX = 472.0

    func L(_ text: String, x: Double = 72, y: Double, width: Double = 400, h: Double = 10) -> ReflowLine {
        ReflowLine(text: text, x: x, y: y, width: width, height: h)
    }

    @Test func joinLinesHyphenJoinsOnlyBeforeLowercase() {
        #expect(ReflowBuilder.joinLines(["el procesa-", "miento de datos"]) == "el procesamiento de datos")
        // Mayúscula a continuación: el guion se conserva y se separa con espacio
        #expect(ReflowBuilder.joinLines(["Ver-", "Brown"]) == "Ver- Brown")
        #expect(ReflowBuilder.joinLines(["uno", "dos"]) == "uno dos")
    }

    @Test func softHyphenAtLineEndJoinsWord() {
        for h in ["\u{00AD}", "\u{0002}", "\u{FFFE}"] {
            #expect(ReflowBuilder.joinLines(["procesa\(h)", "miento de datos"]) == "procesamiento de datos")
            // También con mayúscula siguiente: no es un guion duro
            #expect(ReflowBuilder.joinLines(["Hei\(h)", "Berg"]) == "HeiBerg")
        }
        // Un guion suave solo afecta a la unión con la línea siguiente
        #expect(ReflowBuilder.joinLines(["uno\u{00AD}", "dos", "tres"]) == "unodos tres")
    }

    @Test func softHyphenInsideLineIsDroppedOrShown() {
        // Dentro de una palabra: se quita
        #expect(ReflowBuilder.joinLines(["pro\u{00AD}cesa"]) == "procesa")
        #expect(ReflowBuilder.joinLines(["pro\u{0002}cesa"]) == "procesa")
        // Fuera de una palabra: se ve como "-"
        #expect(ReflowBuilder.joinLines(["a \u{FFFE} b"]) == "a - b")
        #expect(ReflowBuilder.cleanSoftHyphens("x\u{00AD}") == "x-")
        #expect(ReflowBuilder.cleanSoftHyphens("sin guiones") == "sin guiones")
    }

    @Test func joinLinesCollapsesSpacesAndTrims() {
        #expect(ReflowBuilder.joinLines(["  uno   ", "   dos  "]) == "uno dos")
        #expect(ReflowBuilder.joinLines([]) == "")
    }

    @Test func bodyHeightIsMedian() {
        #expect(ReflowBuilder.bodyHeight([]) == 0)
        #expect(ReflowBuilder.bodyHeight([L("a", y: 0, h: 10), L("b", y: 0, h: 12), L("c", y: 0, h: 11)]) == 11)
        // Número par de líneas: media de las dos centrales (10, 11, 12, 30 -> 11.5)
        let even = [L("a", y: 0, h: 30), L("b", y: 0, h: 10), L("c", y: 0, h: 12), L("d", y: 0, h: 11)]
        #expect(ReflowBuilder.bodyHeight(even) == 11.5)
    }

    @Test func displayMathEquationTag() {
        let eq = L("E = mc^2 (3.14)", y: 500)
        #expect(ReflowBuilder.isDisplayMath(eq, columnMinX: minX, columnMaxX: maxX))
        // Prosa con etiqueta: más de tres palabras alfabéticas
        let prose = L("as shown in the previous equation (3.14)", y: 500)
        #expect(!ReflowBuilder.isDisplayMath(prose, columnMinX: minX, columnMaxX: maxX))
    }

    @Test func displayMathCenteredSymbolicLine() {
        // Centrada (x=150, ancho 200) y sin palabras alfabéticas, con símbolo "="
        let centered = L("a = b + c × d", x: 150, y: 500, width: 200)
        #expect(ReflowBuilder.isDisplayMath(centered, columnMinX: minX, columnMaxX: maxX))
        // Prosa normal, no sangrada
        let plain = L("This is a normal sentence of prose.", y: 500)
        #expect(!ReflowBuilder.isDisplayMath(plain, columnMinX: minX, columnMaxX: maxX))
    }

    @Test func headingByHeightOrNumbering() {
        #expect(ReflowBuilder.isHeading(L("Introducción", y: 500, h: 20), bodyHeight: 10))
        #expect(ReflowBuilder.isHeading(L("2.1 Preliminares", y: 500, h: 10), bodyHeight: 10))
        // Frase que acaba en punto: nunca es encabezado
        #expect(!ReflowBuilder.isHeading(L("This is a sentence that ends.", y: 500, h: 10), bodyHeight: 10))
    }

    @Test func blocksSplitParagraphsByGap() {
        let lines = [
            L("Primer párrafo línea uno", y: 700),
            L("continúa aquí", y: 686),
            L("fin primero", y: 672),
            // Hueco de 22 pt: más de 0.7*h y menos de 3*h, así que es un párrafo nuevo sin recorte
            L("Segundo párrafo", y: 640),
        ]
        #expect(ReflowBuilder.blocks(lines: lines, columnMinX: minX, columnMaxX: maxX) == [
            .paragraph("Primer párrafo línea uno continúa aquí fin primero"),
            .paragraph("Segundo párrafo"),
        ])
    }

    @Test func blocksMathGroupBecomesOneCropWithPadding() {
        let lines = [
            L("Sea la ecuación siguiente", y: 700),
            L("a = b + c (3.14)", x: 150, y: 670, width: 200),
            L("∑ x_i = 0", x: 150, y: 652, width: 200),
            L("Como se ve arriba", y: 630),
        ]
        // Grupo de ecuaciones: y de 652 a 680, con 0.6*h = 6 pt de relleno arriba y abajo
        #expect(ReflowBuilder.blocks(lines: lines, columnMinX: minX, columnMaxX: maxX) == [
            .paragraph("Sea la ecuación siguiente"),
            .crop(x: 72, y: 646, width: 400, height: 40),
            .paragraph("Como se ve arriba"),
        ])
    }

    @Test func blocksBigGapBecomesCrop() {
        let lines = [
            L("Texto antes", y: 700),
            // Hueco de 190 pt (> 3*h): posible figura
            L("Texto después", y: 500),
        ]
        #expect(ReflowBuilder.blocks(lines: lines, columnMinX: minX, columnMaxX: maxX) == [
            .paragraph("Texto antes"),
            .crop(x: 72, y: 510, width: 400, height: 190),
            .paragraph("Texto después"),
        ])
    }

    @Test func blocksHeadingThenHyphenatedParagraph() {
        let lines = [
            L("2.1 Preliminares", y: 720),
            L("el procesa-", y: 700),
            L("miento de datos.", y: 686),
        ]
        #expect(ReflowBuilder.blocks(lines: lines, columnMinX: minX, columnMaxX: maxX) == [
            .heading("2.1 Preliminares"),
            .paragraph("el procesamiento de datos."),
        ])
    }

    @Test func blocksIgnoreEmptyLines() {
        let lines = [
            L("   ", y: 720),
            L("Solo una línea", y: 700),
            L("", y: 690),
        ]
        #expect(ReflowBuilder.blocks(lines: lines, columnMinX: minX, columnMaxX: maxX) == [
            .paragraph("Solo una línea"),
        ])
    }
}
