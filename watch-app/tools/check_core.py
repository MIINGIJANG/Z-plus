"""Run the package's current test methods with Swift CLI when XCTest is absent."""
from pathlib import Path
import re, subprocess, tempfile
root = Path(__file__).resolve().parents[1] / 'SleepOnsetCore'
tests = root / 'Tests/SleepOnsetCoreTests'
with tempfile.TemporaryDirectory() as d:
    main = Path(d)/'main.swift'
    contents = """
import Foundation
class XCTestCase {}
func XCTUnwrap<T>(_ x: T?) throws -> T { x! }
func XCTAssertEqual<T: Equatable>(_ a:T,_ b:T,_ note:String="") { precondition(a == b, "\\(a) != \\(b) \\(note)") }
func XCTAssertEqual(_ a:Double,_ b:Double,accuracy:Double,_ note:String="") { precondition(abs(a-b)<=accuracy,note) }
func XCTAssertLessThanOrEqual<T:Comparable>(_ a:T,_ b:T) { precondition(a<=b) }
func XCTAssertNotNil<T>(_ x:T?) { precondition(x != nil) }
"""
    calls = []
    for path in sorted(tests.glob('*Tests.swift')):
        s = path.read_text().replace('import XCTest','').replace('@testable import SleepOnsetCore','')
        s = re.sub(r'let url = try XCTUnwrap\(Bundle.module.*', 'let url = URL(fileURLWithPath: "Fixtures/")' + '.appendingPathComponent(name + ".json")', s)
        contents += s
        for name, throws in re.findall(r'func (test\w+)\(\)( throws)?', s):
            calls.append(('try ' if throws else '') + f'{path.stem}().{name}(); print("PASS {name}")')
    assert len(calls)>=9
    main.write_text(contents+'\n'+'\n'.join(calls))
    subprocess.run(['swiftc','-module-cache-path',root/'.build/cache',*sorted((root/'Sources/SleepOnsetCore').glob('*.swift')),main,'-o',d+'/check'],check=True)
    subprocess.run([d+'/check'],cwd=tests,check=True)
