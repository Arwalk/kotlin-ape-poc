@file:OptIn(kotlin.experimental.ExperimentalNativeApi::class)

import kotlin.native.CName
import kotlin.native.Platform
import kotlin.system.exitProcess

class PocException(message: String) : Exception(message)

data class Point(val x: Int, val y: Int)

class Node(val value: Int, val next: Node?)

// ~200 MiB of allocation churn with a small survivor set; forces several GC
// cycles and then verifies survivor contents (GC correctness, not just survival).
fun gcChurn(): String {
    val survivors = ArrayList<IntArray>()
    var head: Node? = null
    var garbageChecksum = 0L
    for (round in 0 until 50) {
        for (i in 0 until 4) {
            val garbage = IntArray(256 * 1024) { it + round } // 1 MiB each
            garbageChecksum += garbage[100_000].toLong()
        }
        survivors.add(IntArray(1024) { round * 1000 + it })
        head = Node(round, head)
    }
    var badSurvivors = 0
    for ((round, s) in survivors.withIndex()) {
        for (i in s.indices) if (s[i] != round * 1000 + i) badSurvivors++
    }
    var chain = 0
    var n = head
    while (n != null) { chain++; n = n.next }
    return "garbageChecksum=$garbageChecksum survivors=${survivors.size} badSurvivors=$badSurvivors chain=$chain"
}

fun exceptions(): String {
    val sb = StringBuilder()
    try {
        throw PocException("boom")
    } catch (e: PocException) {
        sb.append("caught=${e.message}")
    } finally {
        sb.append(" finally=yes")
    }
    val maybe: String? = null
    val npe = try {
        maybe!!.length
        "no-npe"
    } catch (e: NullPointerException) {
        "npe-caught"
    }
    sb.append(" $npe")
    fun level3(): Nothing = throw PocException("deep")
    fun level2(): Int = level3()
    fun level1(): Int = level2()
    val deep = try { "ret${level1()}" } catch (e: PocException) { "deep=${e.message}" }
    sb.append(" $deep")
    return sb.toString()
}

fun features(): String {
    val p = Point(3, 4)
    val doubled = listOf(1, 2, 3).map { it * 2 }.joinToString("+")
    val captured = 10
    val lambda = { x: Int -> x + captured }
    val s = "kotlin".uppercase().reversed()
    return "point=$p doubled=$doubled lambda=${lambda(32)} s=$s"
}

fun runPoc(args: Array<String>): Int {
    println("CHECK: kotlin-native ${KotlinVersion.CURRENT} on ${Platform.osFamily}/${Platform.cpuArchitecture}")
    println("CHECK: args=[${args.joinToString(",")}]")
    println("CHECK: features ${features()}")
    println("CHECK: exceptions ${exceptions()}")
    println("CHECK: gc ${gcChurn()}")
    println("CHECK: done")
    return 0
}

fun main(args: Array<String>) {
    runPoc(args)
    if (args.firstOrNull() == "exit42") exitProcess(42)
}

@CName("kotlin_poc_run")
fun kotlinPocRun(): Int = runPoc(emptyArray())
