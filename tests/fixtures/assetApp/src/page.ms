// A page that names a program for a Worker, and a define that program is built with.
import { asset } from "../../../../src/loader/asset";

console.log(asset("./counted.ms"));
console.log("counted.ms -d:countedTwice");
